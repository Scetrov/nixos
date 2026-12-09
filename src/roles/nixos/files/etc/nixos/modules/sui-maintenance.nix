{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.scetrov.services.sui-maintenance;
  metricsDirectory = "/var/lib/sui-maintenance-metrics";
  credentialCheck = {
    Type = "oneshot";
    DynamicUser = true;
    UMask = "0077";
    ProtectHome = true;
    ProtectSystem = "strict";
    PrivateTmp = true;
    PrivateNetwork = true;
    NoNewPrivileges = true;
    TimeoutStartSec = "30s";
  };
  source = pkgs.fetchFromGitHub {
    owner = "Scetrov";
    repo = "sui-move-builder";
    rev = cfg.revision;
    inherit (cfg) hash;
  };
in
{
  imports = [ ./sui-maintenance-shadow.nix ];

  options.scetrov.services.sui-maintenance = {
    enable = lib.mkEnableOption "the discovery-only Sui maintenance canary";
    enableMonitoring = lib.mkEnableOption "exporting Sui discovery metrics to Alloy and Prometheus";
    enableHandoffCredentials = lib.mkEnableOption "isolated, on-demand Sui handoff credential checks";
    signingFingerprint = lib.mkOption {
      type = lib.types.nullOr (lib.types.strMatching "([A-F0-9]{40}|[A-F0-9]{64})");
      default = null;
      description = "Public fingerprint of the dedicated OpenPGP signing subkey.";
    };
    withdrawalPolicyFile = lib.mkOption {
      type = lib.types.nullOr lib.types.pathInStore;
      default = null;
      description = "Immutable Nix store path to the independently reviewed, public withdrawal policy JSON. Requires a compatible builder revision.";
    };
    revision = lib.mkOption {
      type = lib.types.strMatching "[0-9a-f]{40}";
      description = "Reviewed full sui-move-builder commit SHA.";
    };
    hash = lib.mkOption {
      type = lib.types.strMatching "sha256-[A-Za-z0-9+/]{43}=";
      description = "Nix SHA-256 SRI hash of the reviewed source tree.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions =
      lib.optional cfg.enableHandoffCredentials {
        assertion = cfg.signingFingerprint != null;
        message = "Sui handoff credential checks require the exact signing subkey fingerprint.";
      }
      ++ lib.optional cfg.enableMonitoring {
        assertion = config.services.alloy.enable && (config.users.groups ? alloy);
        message = "Sui monitoring requires the repository's Alloy module.";
      };
    age.secrets = lib.mkIf cfg.enableHandoffCredentials {
      sui_maintenance_gpg_signing_key = {
        file = /root/secrets/sui_maintenance_gpg_signing_key.age;
        owner = "root";
        group = "root";
        mode = "0400";
      };
      sui_maintenance_github_app_private_key = {
        file = /root/secrets/sui_maintenance_github_app_private_key.age;
        owner = "root";
        group = "root";
        mode = "0400";
      };
    };
    systemd.services.sui-maintenance-signer-check = lib.mkIf cfg.enableHandoffCredentials {
      description = "Check the dedicated Sui signing subkey without creating a tag";
      path = with pkgs; [
        coreutils
        gnugrep
        gnupg
      ];
      environment.LC_ALL = "C";
      serviceConfig = credentialCheck // {
        LoadCredential = [
          "signing-key.asc:${config.age.secrets.sui_maintenance_gpg_signing_key.path}"
        ];
        RuntimeDirectory = "sui-maintenance-signer-check";
        RuntimeDirectoryMode = "0700";
      };
      script = ''
        export GNUPGHOME="$RUNTIME_DIRECTORY/keyring"
        install -d -m 0700 "$GNUPGHOME"
        trap 'gpgconf --kill gpg-agent >/dev/null 2>&1 || true' EXIT
        gpg --batch --quiet --import "$CREDENTIALS_DIRECTORY/signing-key.asc" 2>/dev/null
        keys="$(gpg --batch --list-secret-keys 2>/dev/null)"
        # An unavailable primary key must be the sole primary in the export.
        test "$(grep -c '^sec' <<< "$keys")" -eq 1
        grep -Eq '^sec#[[:space:]]' <<< "$keys"
        printf '%s\n' 'Sui maintenance signer credential check' > "$RUNTIME_DIRECTORY/check"
        gpg --batch --no-tty --pinentry-mode loopback --passphrase "" \
          --local-user ${lib.escapeShellArg "${toString cfg.signingFingerprint}!"} \
          --output "$RUNTIME_DIRECTORY/check.sig" --detach-sign "$RUNTIME_DIRECTORY/check" 2>/dev/null
        gpg --batch --verify "$RUNTIME_DIRECTORY/check.sig" "$RUNTIME_DIRECTORY/check" 2>/dev/null
      '';
    };
    systemd.services.sui-maintenance-pusher-check = lib.mkIf cfg.enableHandoffCredentials {
      description = "Check the Sui GitHub App private key without requesting a token";
      path = [ pkgs.openssl ];
      serviceConfig = credentialCheck // {
        LoadCredential = [
          "github-app.pem:${config.age.secrets.sui_maintenance_github_app_private_key.path}"
        ];
      };
      script = ''
        openssl pkey -in "$CREDENTIALS_DIRECTORY/github-app.pem" -passin pass: -check -noout >/dev/null 2>&1
      '';
    };
    users.groups = lib.mkIf cfg.enableMonitoring { sui-maintenance = { }; };
    users.users.sui-maintenance = lib.mkIf cfg.enableMonitoring {
      isSystemUser = true;
      group = "sui-maintenance";
    };
    systemd.tmpfiles.rules = lib.mkIf cfg.enableMonitoring [
      "d ${metricsDirectory} 2750 sui-maintenance alloy -"
    ];
    services.prometheus = lib.mkIf cfg.enableMonitoring {
      scrapeConfigs = [
        {
          job_name = "sui-maintenance";
          scrape_interval = "60s";
          metrics_path = "/api/v0/component/prometheus.exporter.unix.sui_maintenance/metrics";
          static_configs = [ { targets = [ "127.0.0.1:12345" ]; } ];
        }
      ];
      ruleFiles = [ "${source}/scripts/maintenance/observability/canary.rules.yml" ];
    };
    systemd.services.sui-maintenance = {
      description = "Sui network maintenance discovery-only canary";
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      path = with pkgs; [
        bash
        coreutils
        git
        nodejs
        util-linux
      ];
      environment = {
        GIT_SSL_CAINFO = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
      }
      // lib.optionalAttrs (cfg.withdrawalPolicyFile != null) {
        SUI_MAINTENANCE_WITHDRAWALS_FILE = toString cfg.withdrawalPolicyFile;
      };
      serviceConfig = {
        Type = "oneshot";
        DynamicUser = !cfg.enableMonitoring;
        User = lib.mkIf cfg.enableMonitoring "sui-maintenance";
        Group = lib.mkIf cfg.enableMonitoring "sui-maintenance";
        ReadWritePaths = lib.optionals cfg.enableMonitoring [ metricsDirectory ];
        StateDirectory = "sui-maintenance";
        StateDirectoryMode = "0700";
        UMask = "0077";
        ProtectHome = true;
        ProtectSystem = "strict";
        PrivateTmp = true;
        NoNewPrivileges = true;
        TimeoutStartSec = "2h 1min";
        MemoryMax = "12G";
        CPUQuota = "400%";
        TasksMax = 256;
      };
      script = ''
        recipes="$STATE_DIRECTORY/reviewed-recipes.json"
        if [[ -e "$recipes" || -L "$recipes" ]]; then
          echo 'Candidate recipes are not supported by this discovery-only unit.' >&2
          exit 1
        fi
        exec bash ${source}/scripts/maintenance/run-canary.sh "$STATE_DIRECTORY" ${cfg.revision}
      '';
      postStart = lib.optionalString cfg.enableMonitoring ''
        # Create the temp file in the setgid directory so it inherits group alloy.
        # Alloy can read this one file without access to the private state.
        tmp=$(mktemp '${metricsDirectory}/.sui-canary.XXXXXX')
        trap 'rm -f -- "$tmp"' EXIT
        install -m 0640 -- "$STATE_DIRECTORY/sui-canary.prom" "$tmp"
        mv -fT -- "$tmp" '${metricsDirectory}/sui-canary.prom'
      '';
    };

    systemd.timers.sui-maintenance = {
      description = "Discover official Sui releases hourly";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "hourly";
        Persistent = true;
        RandomizedDelaySec = "5min";
        Unit = "sui-maintenance.service";
      };
    };
  };
}
