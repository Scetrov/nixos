# Evaluate discovery, monitoring, and credential isolation without activating a host.
let
  evaluate =
    withAlloy: settings:
    (import <nixpkgs/nixos/lib/eval-config.nix> {
      system = "x86_64-linux";
      modules = [
        ../src/roles/nixos/files/etc/nixos/modules/sui-maintenance.nix
        ({ lib, ... }: {
          options.age.secrets = lib.mkOption {
            type = lib.types.attrsOf (
              lib.types.submodule (
                { name, ... }: {
                  freeformType = lib.types.attrs;
                  options.path = lib.mkOption { default = "/run/agenix/${name}"; };
                }
              )
            );
            default = { };
          };
          config = {
            system.stateVersion = "26.05";
            scetrov.services.sui-maintenance = settings;
          };
        })
      ]
      ++ (if withAlloy then [ ../src/roles/nixos/files/etc/nixos/modules/alloy.nix ] else [ ]);
    }).config;
  disabled = (evaluate false { }).systemd;
  pin = {
    enable = true;
    revision = "0123456789abcdef0123456789abcdef01234567";
    hash = "sha256-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=";
  };
  enabled = evaluate false pin;
  monitored = evaluate true (pin // { enableMonitoring = true; });
  missingAlloy = evaluate false (pin // { enableMonitoring = true; });
  alloyConfig = monitored.environment.etc."alloy/config.alloy".text;
  service = enabled.systemd.services.sui-maintenance;
  timer = enabled.systemd.timers.sui-maintenance;
  monitoredService = monitored.systemd.services.sui-maintenance;
  credentialed = evaluate false (
    pin
    // {
      enableHandoffCredentials = true;
      signingFingerprint = "0000000000000000000000000000000000000000";
    }
  );
  checks = credentialed.systemd.services;
  signer = checks.sui-maintenance-signer-check;
  pusher = checks.sui-maintenance-pusher-check;
  noFingerprint = evaluate false (pin // { enableHandoffCredentials = true; });
  shadowSettings =
    arm:
    pin
    // {
      enableMonitoring = true;
      shadowTrial = {
        inherit arm;
        enable = true;
        date = "2026-12-08";
        commit = "0123456789abcdef0123456789abcdef01234567";
        bundleSha256 = builtins.hashString "sha256" "bundle";
        recipeSha256 = builtins.hashString "sha256" "recipe";
        image = "ghcr.io/example/maintenance@sha256:${builtins.hashString "sha256" "image"}";
        subIdStart = 231072;
      };
    };
  shadow = evaluate true (shadowSettings true);
  smoke = evaluate true (shadowSettings false);
  smokeService = smoke.systemd.services.sui-maintenance-shadow;
  shadowService = shadow.systemd.services.sui-maintenance-shadow;
  lib = (import <nixpkgs> { }).lib;
in
assert !(disabled.services ? sui-maintenance);
assert !(disabled.timers ? sui-maintenance);
assert service.serviceConfig.DynamicUser;
assert service.serviceConfig.StateDirectoryMode == "0700";
assert service.serviceConfig.NoNewPrivileges;
assert service.serviceConfig.LoadCredential or [ ] == [ ];
assert service.serviceConfig.TimeoutStartSec == "2h 1min";
assert lib.hasInfix "reviewed-recipes.json" service.script;
assert lib.hasInfix "run-canary.sh" service.script;
assert timer.timerConfig.OnCalendar == "hourly";
assert timer.timerConfig.Persistent;
assert timer.timerConfig.Unit == "sui-maintenance.service";
assert timer.timerConfig.RandomizedDelaySec == "5min";
assert timer.wantedBy == [ "timers.target" ];
assert enabled.services.prometheus.scrapeConfigs == [ ];
assert monitored.services.alloy.enable;
assert lib.hasInfix ''prometheus.exporter.unix "sui_maintenance"'' alloyConfig;
assert lib.hasInfix ''replacement   = "sui-maintenance"'' alloyConfig;
assert builtins.any (
  check: !check.assertion && check.message == "Sui monitoring requires the repository's Alloy module."
) missingAlloy.assertions;
assert !monitoredService.serviceConfig.DynamicUser;
assert monitoredService.serviceConfig.StateDirectoryMode == "0700";
assert monitoredService.serviceConfig.User == "sui-maintenance";
assert monitoredService.serviceConfig.ReadWritePaths == [ "/var/lib/sui-maintenance-metrics" ];
assert lib.hasInfix "install -m 0640" monitoredService.postStart;
assert lib.hasInfix "mv -fT" monitoredService.postStart;
assert builtins.elem "d /var/lib/sui-maintenance-metrics 2750 sui-maintenance alloy -"
  monitored.systemd.tmpfiles.rules;
assert
  (builtins.head monitored.services.prometheus.scrapeConfigs).metrics_path
  == "/api/v0/component/prometheus.exporter.unix.sui_maintenance/metrics";
assert lib.hasSuffix "/canary.rules.yml" (
  builtins.toString (builtins.head monitored.services.prometheus.ruleFiles)
);
assert !(monitored.systemd.services ? sui-maintenance-shadow);
assert monitoredService.unitConfig.OnSuccess or null == null;
assert smoke.systemd.services.sui-maintenance.unitConfig.OnSuccess or null == null;
assert smokeService.serviceConfig.ExecCondition or null == null;
assert smokeService.wantedBy == [ "multi-user.target" ];
assert lib.hasInfix "Shadow smoke passed" smokeService.script;
assert !(lib.hasInfix "Shadow smoke passed" shadowService.script);
assert shadowService.wantedBy == [ ];
assert
  shadow.systemd.services.sui-maintenance.unitConfig.OnSuccess == "sui-maintenance-shadow.service";
assert shadow.systemd.services.sui-maintenance.serviceConfig.NoNewPrivileges;
assert
  shadow.systemd.timers.sui-maintenance.timerConfig
  == monitored.systemd.timers.sui-maintenance.timerConfig;
assert shadowService.serviceConfig.MemoryMax == "6G";
assert shadowService.serviceConfig.CPUWeight == 25;
assert shadowService.serviceConfig.KillMode == "control-group";
assert shadowService.serviceConfig.StateDirectory == "sui-maintenance-shadow";
assert shadowService.serviceConfig.StateDirectoryMode == "0700";
assert shadowService.serviceConfig.User == "sui-maintenance-shadow";
assert shadowService.serviceConfig.LoadCredential or [ ] == [ ];
assert builtins.attrNames shadow.age.secrets == [ "loki_token" ];
assert lib.hasInfix "memory.max" shadowService.script;
assert lib.hasInfix "sha256sum -c --status" shadowService.script;
assert lib.hasInfix "sui_shadow_canary_" shadowService.postStart;
assert lib.hasInfix ''job_name = "sui-maintenance-shadow"''
  shadow.environment.etc."alloy/config.alloy".text;
assert !(lib.hasInfix "sui_maintenance_shadow" alloyConfig);
assert !(monitored.systemd.services ? sui-maintenance-signer-check);
assert !(monitored.systemd.services ? sui-maintenance-pusher-check);
assert builtins.attrNames monitored.age.secrets == [ "loki_token" ];
assert checks.sui-maintenance.serviceConfig.LoadCredential or [ ] == [ ];
assert
  builtins.attrNames credentialed.age.secrets == [
    "sui_maintenance_github_app_private_key"
    "sui_maintenance_gpg_signing_key"
  ];
assert builtins.all (
  secret: secret.owner == "root" && secret.group == "root" && secret.mode == "0400"
) (builtins.attrValues credentialed.age.secrets);
assert
  signer.serviceConfig.LoadCredential == [
    "signing-key.asc:/run/agenix/sui_maintenance_gpg_signing_key"
  ];
assert
  pusher.serviceConfig.LoadCredential == [
    "github-app.pem:/run/agenix/sui_maintenance_github_app_private_key"
  ];
assert builtins.all
  (
    service:
    service.wantedBy == [ ]
    && service.serviceConfig.DynamicUser
    && service.serviceConfig.PrivateNetwork
    && service.serviceConfig.NoNewPrivileges
  )
  [
    signer
    pusher
  ];
assert builtins.attrNames credentialed.systemd.timers == builtins.attrNames enabled.systemd.timers;
assert builtins.any (
  check: !check.assertion && lib.hasPrefix "Sui handoff credential" check.message
) noFingerprint.assertions;
true
