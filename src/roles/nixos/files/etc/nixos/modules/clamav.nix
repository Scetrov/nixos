{
  config,
  lib,
  pkgs,
  ...
}:

let
  mutableScanDirectories = [
    "/home/scetrov"
  ];

  lowValueExclusions = [
    "^/var/lib/clamav(/|$)"
    "^/var/lib/containers(/|$)"
    "^/var/lib/loki(/|$)"
    "^/var/lib/tempo(/|$)"
    "^/var/lib/pyroscope(/|$)"
    "^/var/lib/authentik/postgresql-data(/|$)"
    "^/var/lib/dependency-track/postgresql-data(/|$)"
  ];

  clamavDatabaseConditions = [
    "/var/lib/clamav/main.{c[vl]d,inc}"
    "/var/lib/clamav/daily.{c[vl]d,inc}"
  ];
in
{
  services.clamav = {
    daemon = {
      enable = true;
      settings = {
        LocalSocketMode = "660";
        ExtendedDetectionInfo = true;
        OfficialDatabaseOnly = true;
        AlertExceedsMax = true;
        ExcludePath = lowValueExclusions;
      };
    };

    updater = {
      enable = true;
      interval = "hourly";
      frequency = 12;
      # Deliberately rely on clamd SelfCheck for reloads instead of NotifyClamd.
      # With socket activation, NotifyClamd can deadlock during first-run
      # bootstrap when freshclam updates signatures before clamd has started.
    };

    scanner = {
      enable = true;
      interval = "*-*-* 03:15:00";
      scanDirectories = mutableScanDirectories;
    };
  };

  # Keep ClamAV on-access scanning disabled by default here. ClamAV's own
  # guidance recommends targeting specific ingress paths instead of trying to
  # watch the whole filesystem, which can cause unnecessary load or lockups.
  systemd.timers = {
    clamav-freshclam.timerConfig = {
      Persistent = true;
      RandomizedDelaySec = "15m";
    };

    clamdscan.timerConfig = {
      Persistent = true;
      RandomizedDelaySec = "45m";
    };
  };

  systemd.services = {
    clamav-daemon = {
      wants = lib.mkForce [ ];
      unitConfig.ConditionPathExistsGlob = clamavDatabaseConditions;
      serviceConfig = {
        Restart = "on-failure";
        RestartSec = "30s";
      };
    };

    clamav-init-database = {
      description = "Bootstrap ClamAV signature database";
      wantedBy = [ "clamav-daemon.service" ];
      before = [ "clamav-daemon.service" ];
      unitConfig.ConditionPathExistsGlob = map (path: "!${path}") clamavDatabaseConditions;
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${pkgs.systemd}/bin/systemctl start --wait clamav-freshclam.service";
      };
    };

    clamdscan.serviceConfig = {
      ExecStart = lib.mkForce (
        lib.escapeShellArgs (
          [
            "${pkgs.python3}/bin/python3"
            "${./clamav-scan.py}"
            "${config.services.clamav.package}/bin/clamdscan"
            "--multiscan"
            "--fdpass"
            "--infected"
            "--allmatch"
          ]
          ++ config.services.clamav.scanner.scanDirectories
        )
      );
      Nice = 10;
      IOSchedulingClass = "best-effort";
      IOSchedulingPriority = 7;
    };
  };
}
