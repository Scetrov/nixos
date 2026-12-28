{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.scetrov.services.authentik;
  stateDir = "/var/lib/authentik";
  dataDir = "${stateDir}/data";
  brandingDir = "${stateDir}/branding";
  templatesDir = "${stateDir}/templates";
  postgresqlDataDir = "${stateDir}/postgresql-data";
  postgresqlPasswordFile = "${stateDir}/postgresql-password";
  authentikEnvFile = "${stateDir}/authentik.env";
  authentikSecretFiles = [
    "/root/secrets/authentik_admin_user.age"
    "/root/secrets/authentik_admin_password.age"
    "/root/secrets/authentik_bootstrap_password.age"
    "/root/secrets/authentik_bootstrap_email.age"
    "/root/secrets/authentik_bootstrap_token.age"
    "/root/secrets/authentik_api_token.age"
    "/root/secrets/authentik_postgresql_password.age"
    "/root/secrets/authentik_secret_key.age"
    "/root/secrets/grafana_authentik_client_id.age"
    "/root/secrets/grafana_authentik_client_secret.age"
  ];

  # The authentik-config Ansible role now bootstraps custom blueprints over the
  # Authentik API after the service is reachable. Keep Authentik's packaged
  # /blueprints tree available, and mount optional local file-based blueprints
  # under /blueprints/custom so they are discovered without shadowing defaults.
  authentikPrepareEnvScript = pkgs.writeShellScript "authentik-prepare-env" ''
        set -euo pipefail

        ${pkgs.coreutils}/bin/install -d -m 0750 ${stateDir} ${dataDir} ${templatesDir}
        ${pkgs.coreutils}/bin/install -d -m 0755 ${brandingDir}
        ${pkgs.coreutils}/bin/install -m 0444 ${config.age.secrets.authentik_postgresql_password.path} ${postgresqlPasswordFile}

        export AUTHENTIK_ENV_FILE=${authentikEnvFile}
        export AUTHENTIK_SECRET_KEY_FILE=${config.age.secrets.authentik_secret_key.path}
        export AUTHENTIK_POSTGRESQL_PASSWORD_FILE=${config.age.secrets.authentik_postgresql_password.path}
        export AUTHENTIK_BOOTSTRAP_PASSWORD_FILE=${config.age.secrets.authentik_bootstrap_password.path}
        export AUTHENTIK_BOOTSTRAP_EMAIL_FILE=${config.age.secrets.authentik_bootstrap_email.path}
        export AUTHENTIK_BOOTSTRAP_TOKEN_FILE=${config.age.secrets.authentik_bootstrap_token.path}

        # --- Write the environment file ---
        ${pkgs.python3}/bin/python3 <<'PY'
    import os
    import tempfile
    from pathlib import Path


    def read_secret(name: str, env_var: str) -> str:
        value = Path(os.environ[env_var]).read_text()
        value = value.rstrip("\r\n")
        if "\n" in value or "\r" in value:
            raise SystemExit(f"{name} contains embedded newlines, which are not supported in Podman environment files")
        return value


    env_path = Path(os.environ["AUTHENTIK_ENV_FILE"])
    entries = {
        "AUTHENTIK_POSTGRESQL__HOST": "postgres.net.scetrov.live",
        "AUTHENTIK_POSTGRESQL__SSLMODE": "verify-full",
        "AUTHENTIK_POSTGRESQL__SSLROOTCERT": "/etc/ssl/certs/ca-certificates.crt",
        "AUTHENTIK_POSTGRESQL__NAME": "authentik",
        "AUTHENTIK_POSTGRESQL__USER": "authentik",
        "AUTHENTIK_POSTGRESQL__PORT": "5432",
        "AUTHENTIK_BLUEPRINTS_DIR": "/blueprints",
        "AUTHENTIK_POSTGRESQL__PASSWORD": read_secret("AUTHENTIK_POSTGRESQL__PASSWORD", "AUTHENTIK_POSTGRESQL_PASSWORD_FILE"),
        "AUTHENTIK_BOOTSTRAP_PASSWORD": read_secret("AUTHENTIK_BOOTSTRAP_PASSWORD", "AUTHENTIK_BOOTSTRAP_PASSWORD_FILE"),
        "AUTHENTIK_BOOTSTRAP_EMAIL": read_secret("AUTHENTIK_BOOTSTRAP_EMAIL", "AUTHENTIK_BOOTSTRAP_EMAIL_FILE"),
        "AUTHENTIK_BOOTSTRAP_TOKEN": read_secret("AUTHENTIK_BOOTSTRAP_TOKEN", "AUTHENTIK_BOOTSTRAP_TOKEN_FILE"),
        "AUTHENTIK_SECRET_KEY": read_secret("AUTHENTIK_SECRET_KEY", "AUTHENTIK_SECRET_KEY_FILE"),
    }

    with tempfile.NamedTemporaryFile("w", dir=env_path.parent, delete=False, encoding="utf-8") as handle:
        for key, value in entries.items():
            handle.write(f"{key}={value}\n")
        temp_path = Path(handle.name)

    temp_path.chmod(0o600)
    temp_path.replace(env_path)
    PY
  '';
in
{
  imports = [ ./postgresql-tls.nix ];

  options.scetrov.services.authentik = {
    enable = lib.mkEnableOption "Authentik identity service";

    domain = lib.mkOption {
      type = lib.types.str;
      default = "identity.net.scetrov.live";
      description = "Public domain used for the Authentik web UI.";
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 9000;
      description = "Local Authentik HTTP port proxied by Caddy.";
    };

    image = lib.mkOption {
      type = lib.types.str;
      default = "ghcr.io/goauthentik/server:2026.11.1@sha256:14657b22a2a406c7f33bf4884c6bef5ae69ac328fd9e8df183adccd9b28f1c9d";
      description = "Container image used for the Authentik server and worker.";
    };

    postgresqlImage = lib.mkOption {
      type = lib.types.str;
      default = "docker.io/library/postgres:17-alpine@sha256:b0f9560a2de083e2cc7382e75f808c7381a32852a7ec49117deedb300e552b24";
      description = "Container image used for PostgreSQL.";
    };

    postgresqlPort = lib.mkOption {
      type = lib.types.port;
      default = 5433;
      description = "Host port for Authentik PostgreSQL container (maps to 5432 inside container).";
    };

    postgresqlMemoryLimit = lib.mkOption {
      type = lib.types.str;
      default = "2g";
      description = "Memory limit for PostgreSQL container.";
    };

    postgresqlCpuLimit = lib.mkOption {
      type = lib.types.str;
      default = "1.0";
      description = "CPU limit for PostgreSQL container (in cores).";
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      age.secrets.authentik_secret_key = {
        file = /root/secrets/authentik_secret_key.age;
        owner = "root";
        group = "root";
        mode = "0400";
      };

      age.secrets.authentik_postgresql_password = {
        file = /root/secrets/authentik_postgresql_password.age;
        owner = "root";
        group = "root";
        mode = "0444";
      };

      age.secrets.authentik_admin_user = {
        file = /root/secrets/authentik_admin_user.age;
        owner = "root";
        group = "root";
        mode = "0400";
      };

      age.secrets.authentik_admin_password = {
        file = /root/secrets/authentik_admin_password.age;
        owner = "root";
        group = "root";
        mode = "0400";
      };

      age.secrets.authentik_bootstrap_password = {
        file = /root/secrets/authentik_bootstrap_password.age;
        owner = "root";
        group = "root";
        mode = "0400";
      };

      age.secrets.authentik_bootstrap_email = {
        file = /root/secrets/authentik_bootstrap_email.age;
        owner = "root";
        group = "root";
        mode = "0400";
      };

      age.secrets.authentik_bootstrap_token = {
        file = /root/secrets/authentik_bootstrap_token.age;
        owner = "root";
        group = "root";
        mode = "0400";
      };

      age.secrets.authentik_api_token = {
        file = /root/secrets/authentik_api_token.age;
        owner = "root";
        group = "root";
        mode = "0400";
      };

      age.secrets.grafana_authentik_client_id = {
        file = /root/secrets/grafana_authentik_client_id.age;
        owner = "root";
        group = "root";
        mode = "0400";
      };

      age.secrets.grafana_authentik_client_secret = {
        file = /root/secrets/grafana_authentik_client_secret.age;
        owner = "root";
        group = "root";
        mode = "0400";
      };

      networking.firewall.allowedTCPPorts = [
        80
        443
      ];

      systemd.tmpfiles.rules = [
        "d ${stateDir} 0750 root root - -"
        "d ${dataDir} 0750 root root - -"
        # Public branding must be traversable by the unprivileged container user.
        "d ${brandingDir} 0755 root root - -"
        "d ${templatesDir} 0750 root root - -"
      ];

      systemd.services.authentik-prepare-env = {
        description = "Prepare Authentik environment file and Blueprints";
        unitConfig.DefaultDependencies = false;
        wantedBy = [ "multi-user.target" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = authentikPrepareEnvScript;
        };
      };

      systemd.services.authentik-network = {
        description = "Create authentik Podman network";
        before = [
          "podman-authentik-postgresql.service"
          "podman-authentik-server.service"
          "podman-authentik-worker.service"
        ];
        wantedBy = [ "multi-user.target" ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${pkgs.podman}/bin/podman network create --ignore authentik";
          ExecStop = "${pkgs.podman}/bin/podman network rm -f authentik";
        };
      };

      systemd.services.podman-authentik-postgresql = {
        after = [
          "authentik-prepare-env.service"
          "authentik-network.service"
        ];
        requires = [
          "authentik-prepare-env.service"
          "authentik-network.service"
        ];
      };

      systemd.services.podman-authentik-server = {
        after = [
          "podman-authentik-postgresql.service"
          "authentik-network.service"
          "authentik-prepare-env.service"
        ];
        requires = [
          "podman-authentik-postgresql.service"
          "authentik-prepare-env.service"
          "authentik-network.service"
        ];
      };

      systemd.services.podman-authentik-worker = {
        after = [
          "podman-authentik-postgresql.service"
          "authentik-network.service"
          "authentik-prepare-env.service"
        ];
        requires = [
          "podman-authentik-postgresql.service"
          "authentik-prepare-env.service"
          "authentik-network.service"
        ];
      };

      virtualisation.oci-containers.containers = {
        authentik-postgresql = {
          image = cfg.postgresqlImage;
          autoStart = true;
          extraOptions = [
            "--network=authentik"
            # Private Podman DNS only; host clients use habiki.net.scetrov.live.
            "--network-alias=postgres.net.scetrov.live"
            "--memory=${cfg.postgresqlMemoryLimit}"
            "--cpus=${cfg.postgresqlCpuLimit}"
          ];
          environment = {
            POSTGRES_USER = "authentik";
            POSTGRES_PASSWORD_FILE = postgresqlPasswordFile;
            POSTGRES_DB = "authentik";
          };
          ports = [ "${toString cfg.postgresqlPort}:5432" ];
          volumes = [
            "${postgresqlDataDir}:/var/lib/postgresql/data:U"
            "${postgresqlPasswordFile}:${postgresqlPasswordFile}:ro"
          ];
        };

        authentik-server = {
          image = cfg.image;
          autoStart = true;
          cmd = [ "server" ];
          environmentFiles = [ authentikEnvFile ];
          extraOptions = [
            "--shm-size=512m"
            "--network=authentik"
          ];
          ports = [ "127.0.0.1:${toString cfg.port}:9000" ];
          volumes = [
            "${dataDir}:/data:U"
            "${brandingDir}:/web/dist/branding:U"
            "${templatesDir}:/blueprints/custom:U"
            "${config.age.secrets.authentik_secret_key.path}:${config.age.secrets.authentik_secret_key.path}:ro"
            "${config.age.secrets.authentik_postgresql_password.path}:${config.age.secrets.authentik_postgresql_password.path}:ro"
            "${config.age.secrets.authentik_bootstrap_password.path}:${config.age.secrets.authentik_bootstrap_password.path}:ro"
            "${config.age.secrets.authentik_api_token.path}:${config.age.secrets.authentik_api_token.path}:ro"
            "${config.age.secrets.authentik_bootstrap_token.path}:${config.age.secrets.authentik_bootstrap_token.path}:ro"
          ];
        };

        authentik-worker = {
          image = cfg.image;
          autoStart = true;
          cmd = [ "worker" ];
          environmentFiles = [ authentikEnvFile ];
          extraOptions = [
            "--shm-size=512m"
            "--network=authentik"
          ];
          volumes = [
            "${dataDir}:/data:U"
            "${brandingDir}:/web/dist/branding:U"
            "${templatesDir}:/blueprints/custom:U"
            "${config.age.secrets.authentik_secret_key.path}:${config.age.secrets.authentik_secret_key.path}:ro"
            "${config.age.secrets.authentik_postgresql_password.path}:${config.age.secrets.authentik_postgresql_password.path}:ro"
            "${config.age.secrets.authentik_bootstrap_password.path}:${config.age.secrets.authentik_bootstrap_password.path}:ro"
            "${config.age.secrets.authentik_api_token.path}:${config.age.secrets.authentik_api_token.path}:ro"
            "${config.age.secrets.authentik_bootstrap_token.path}:${config.age.secrets.authentik_bootstrap_token.path}:ro"
          ];
        };
      };

      services.caddy = {
        enable = true;
        virtualHosts."${cfg.domain}" = {
          useACMEHost = "scetrov.live";
          extraConfig = ''
            encode zstd gzip
            reverse_proxy 127.0.0.1:${toString cfg.port}
          '';
        };
      };
    })

    (lib.mkIf (!cfg.enable) {
      system.activationScripts.authentikCleanup.text =
        let
          escapedSecretFiles = lib.concatMapStringsSep " " lib.escapeShellArg authentikSecretFiles;
        in
        ''
          set -euo pipefail

          systemctl=${config.systemd.package}/bin/systemctl
          podman=${pkgs.podman}/bin/podman

          "$systemctl" stop \
            podman-authentik-server.service \
            podman-authentik-worker.service \
            podman-authentik-postgresql.service \
            authentik-prepare-env.service \
            || true

          "$podman" rm -f authentik-server authentik-worker authentik-postgresql >/dev/null 2>&1 || true
          "$podman" image rm ${lib.escapeShellArg cfg.image} ${lib.escapeShellArg cfg.postgresqlImage} >/dev/null 2>&1 || true

          rm -rf ${lib.escapeShellArg stateDir}
          rm -f ${escapedSecretFiles}

          "$systemctl" reset-failed \
            podman-authentik-server.service \
            podman-authentik-worker.service \
            podman-authentik-postgresql.service \
            authentik-prepare-env.service \
            >/dev/null 2>&1 || true
        '';
    })
  ];
}
