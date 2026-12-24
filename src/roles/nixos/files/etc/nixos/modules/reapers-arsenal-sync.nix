{
  config,
  lib,
  pkgs,
  ...
}:
let
  name = "reapers-arsenal-sync";
  cfg = config.scetrov.services.${name};
  script = ../pkgs/reapers-arsenal-sync.py;
  scanner = pkgs.writeText "reapers-arsenal-gitleaks.toml" ''
    [extend]
    useDefault = true
  '';
  python = pkgs.python3.withPackages (ps: [
    ps.pyjwt
    ps.cryptography
  ]);
in
{
  options.scetrov.services.${name} = {
    enable = lib.mkEnableOption "code-only private Reapers Arsenal main sync after operator approval";
    destinationId = lib.mkOption {
      type = lib.types.ints.unsigned;
      default = 0;
      description = "Immutable GitHub ID of the reviewed frontier-reapers/reapers-arsenal repository.";
    };
    sourceAppId = lib.mkOption {
      type = lib.types.ints.unsigned;
      default = 0;
      description = "Public App ID of the dedicated read-only Scetrov GitHub App.";
    };
    destinationAppId = lib.mkOption {
      type = lib.types.ints.unsigned;
      default = 0;
      description = "Public App ID of the dedicated frontier-reapers publishing GitHub App.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion =
          config.networking.hostName == "habiki"
          && cfg.destinationId > 0
          && cfg.sourceAppId > 0
          && cfg.destinationAppId > 0
          && cfg.sourceAppId != cfg.destinationAppId;
        message = "Reapers Arsenal sync requires Habiki, the approved private destination repository ID and two distinct App IDs.";
      }
    ];

    age.secrets = {
      reapers_arsenal_sync_source_app_key.file = /root/secrets/reapers_arsenal_sync_source_app_key.age;
      reapers_arsenal_sync_destination_app_key.file = /root/secrets/reapers_arsenal_sync_destination_app_key.age;
    };

    systemd.services.${name} = {
      description = "Sync scanned Reapers Arsenal main to the private contribution repository";
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      path = [
        pkgs.git
        pkgs.gitleaks
      ];
      serviceConfig = {
        Type = "oneshot";
        DynamicUser = true;
        StateDirectory = name;
        StateDirectoryMode = "0700";
        UMask = "0077";
        LoadCredential = [
          "source.pem:${config.age.secrets.reapers_arsenal_sync_source_app_key.path}"
          "destination.pem:${config.age.secrets.reapers_arsenal_sync_destination_app_key.path}"
        ];
        ExecStart = "${python}/bin/python3 ${script} ${scanner} ${toString cfg.destinationId} ${toString cfg.sourceAppId} ${toString cfg.destinationAppId}";
        NoNewPrivileges = true;
        ProtectHome = true;
        ProtectSystem = "strict";
        PrivateTmp = true;
        PrivateDevices = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectControlGroups = true;
        RestrictSUIDSGID = true;
        RestrictAddressFamilies = [
          "AF_UNIX"
          "AF_INET"
          "AF_INET6"
        ];
        CapabilityBoundingSet = "";
        TimeoutStartSec = "10min";
        MemoryMax = "1G";
        TasksMax = 32;
      };
    };

    systemd.timers.${name} = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "*:0/15";
        Persistent = true;
        RandomizedDelaySec = 30;
      };
    };
  };
}
