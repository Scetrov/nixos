{ config, lib, ... }:

{
  users.users.alloy = {
    isSystemUser = true;
    group = "alloy";
    extraGroups = [
      "adm"
      "systemd-journal"
    ];
  };
  users.groups.alloy = { };

  age.secrets.loki_token = {
    file = /root/secrets/loki_token.age;
    owner = "alloy";
  };

  environment.etc."alloy/config.alloy".text = ''
    loki.write "central" {
      endpoint {
        url = "https://metrics.net.scetrov.live/loki/api/v1/push"
        basic_auth {
          username = "log-pusher"
          password_file = "/run/agenix/loki_token"
        }
      }
    }

    loki.relabel "journal" {
      forward_to = []

      rule {
        source_labels = ["__journal__systemd_unit"]
        target_label  = "unit"
      }

      rule {
        source_labels = ["__journal__systemd_unit"]
        regex         = "(frontier-indexer-prepare-env|frontier-indexer-network|frontier-indexer-wait-for-db|frontier-indexer-schema-reset|frontier-indexer-db-preflight|podman-frontier-(indexer|timescaledb))\\.service"
        replacement   = "frontier-indexer"
        target_label  = "service"
      }

      rule {
        source_labels = ["__journal__systemd_unit"]
        regex         = "(dtrack-apiserver-prepare-env|dtrack-frontend-prepare-env|dtrack-network|podman-dtrack-(apiserver|frontend|db))\\.service"
        replacement   = "dependency-track"
        target_label  = "service"
      }

      rule {
        source_labels = ["__journal__systemd_unit"]
        regex         = "(penpot-(prepare-env|network)|podman-penpot-(postgres|valkey|backend|frontend|exporter|mcp))\\.service"
        replacement   = "penpot"
        target_label  = "service"
      }

      rule {
        source_labels = ["__journal__systemd_unit"]
        regex         = "github-sbom-collector\\.service"
        replacement   = "github-sbom-collector"
        target_label  = "service"
      }

      rule {
        source_labels = ["__journal__systemd_unit"]
        regex         = "(postgresql-tls-prepare|authentik-prepare-env|authentik-network|podman-authentik-(postgresql|server|worker))\\.service"
        replacement   = "authentik"
        target_label  = "service"
      }

      rule {
        source_labels = ["__journal__systemd_unit"]
        regex         = "(oncall-prepare-env|oncall-migrate|podman-oncall-(engine|celery|postgres|redis))\\.service"
        replacement   = "oncall"
        target_label  = "service"
      }

      rule {
        source_labels = ["__journal__systemd_unit"]
        regex         = "(hermes-webui-oci-setup|podman-hermes-(agent|webui|dashboard|caddy))\\.service"
        replacement   = "hermes"
        target_label  = "service"
      }

      rule {
        source_labels = ["__journal__systemd_unit"]
        regex         = "(home-assistant-bootstrap-owner|podman-homeassistant)\\.service"
        replacement   = "home-assistant"
        target_label  = "service"
      }

      ${lib.optionalString (config.scetrov.services.tinysurge-discord.enable or false) ''
        rule {
          source_labels = ["__journal__systemd_unit"]
          regex         = "podman-tinysurge-discord\\.service"
          replacement   = "tinysurge-discord"
          target_label  = "service"
        }
      ''}

      ${lib.optionalString (config.scetrov.services.miniflux.enable or false) ''
        rule {
          source_labels = ["__journal__systemd_unit"]
          regex         = "miniflux(-dbsetup|-subscriptions(-plan)?)?\\.service"
          replacement   = "miniflux"
          target_label  = "service"
        }
      ''}

      ${lib.optionalString (config.scetrov.services.filebrowser.enable or false) ''
        rule {
          source_labels = ["__journal__systemd_unit"]
          regex         = "(podman-filebrowser|filebrowser-reconcile)\\.service"
          replacement   = "filebrowser"
          target_label  = "service"
        }
      ''}

      rule {
        source_labels = ["__journal__systemd_unit"]
        regex         = "forgejo(-mirrors)?\\.service"
        replacement   = "forgejo"
        target_label  = "service"
      }

      rule {
        source_labels = ["__journal__systemd_unit"]
        regex         = "github-repository-observability\\.service"
        replacement   = "github-repository-observability"
        target_label  = "service"
      }

      rule {
        source_labels = ["__journal__systemd_unit"]
        regex         = "ai-usage-exporter\\.service"
        replacement   = "ai-usage-exporter"
        target_label  = "service"
      }

      rule {
        source_labels = ["__journal__systemd_unit"]
        regex         = "project-zomboid\\.service"
        replacement   = "project-zomboid"
        target_label  = "service"
      }

      rule {
        source_labels = ["__journal__systemd_unit"]
        regex         = "sui-maintenance(-(signer|pusher)-check)?\\.service"
        replacement   = "sui-maintenance"
        target_label  = "service"
      }

      rule {
        source_labels = ["__journal_syslog_identifier"]
        target_label  = "syslog_identifier"
      }

      rule {
        source_labels = ["__journal_priority_keyword"]
        target_label  = "journal_priority"
      }
    }

    loki.source.journal "systemd" {
      forward_to    = [loki.write.central.receiver]
      relabel_rules = loki.relabel.journal.rules
      labels = {
        host = "${config.networking.hostName}",
        job  = "systemd-journal",
      }
    }

    local.file_match "varlogs" {
      path_targets = [{
        __path__ = "/var/log/*.log",
        host     = "${config.networking.hostName}",
        job      = "varlogs",
      }]
    }

    loki.source.file "varlogs" {
      targets    = local.file_match.varlogs.targets
      forward_to = [loki.write.central.receiver]
    }

    prometheus.exporter.unix "local" {
      include_exporter_metrics = true
      ${lib.optionalString (config.scetrov.services.github-sbom-collector.enable or false) ''
        textfile {
          directory = "/var/lib/github-sbom-collector-metrics"
        }
      ''}
    }

    ${lib.optionalString (config.scetrov.services.forgejo.mirrors.enable or false) ''
      prometheus.exporter.unix "forgejo_mirrors" {
        set_collectors = ["textfile"]
        textfile {
          directory = "/var/lib/forgejo-mirrors-metrics"
        }
      }
      discovery.relabel "forgejo_mirrors" {
        targets = prometheus.exporter.unix.forgejo_mirrors.targets
        rule {
          target_label = "job"
          replacement = "forgejo-mirrors"
        }
        rule {
          target_label = "service"
          replacement = "forgejo-mirrors"
        }
      }
      prometheus.scrape "forgejo_mirrors" {
        targets = discovery.relabel.forgejo_mirrors.output
        forward_to = [prometheus.remote_write.central.receiver]
        job_name = "forgejo-mirrors"
        scrape_interval = "60s"
      }
    ''}

    ${lib.optionalString (config.systemd.services ? xrdp-crl-monitor) ''
      prometheus.exporter.unix "xrdp_pki" {
        set_collectors = ["textfile"]
        textfile {
          directory = "/var/lib/xrdp-crl-metrics"
        }
      }
      prometheus.scrape "xrdp_pki" {
        targets = prometheus.exporter.unix.xrdp_pki.targets
        forward_to = [prometheus.remote_write.central.receiver]
        job_name = "xrdp-pki"
        scrape_interval = "60s"
      }
    ''}

    ${lib.optionalString
      (
        (config.scetrov.services.sui-maintenance.enable or false)
        && (config.scetrov.services.sui-maintenance.enableMonitoring or false)
      )
      ''
        // Habiki Prometheus scrapes this loopback endpoint to evaluate alert rules.
        prometheus.exporter.unix "sui_maintenance" {
          set_collectors = ["textfile"]
          textfile {
            directory = "/var/lib/sui-maintenance-metrics"
          }
        }
      ''
    }

    ${lib.optionalString
      (
        (config.scetrov.services.sui-maintenance.shadowTrial.enable or false)
        && (config.scetrov.services.sui-maintenance.shadowTrial.arm or false)
      )
      ''
        prometheus.exporter.unix "sui_maintenance_shadow" {
          set_collectors = ["textfile"]
          textfile {
            directory = "/var/lib/sui-maintenance-shadow-metrics"
          }
        }

        prometheus.scrape "sui_maintenance_shadow" {
          targets = prometheus.exporter.unix.sui_maintenance_shadow.targets
          forward_to = [prometheus.remote_write.central.receiver]
          job_name = "sui-maintenance-shadow"
          scrape_interval = "60s"
        }
      ''
    }

    prometheus.scrape "local" {
      targets    = prometheus.exporter.unix.local.targets
      forward_to = [prometheus.remote_write.central.receiver]

      job_name = "node"
      scrape_interval = "15s"

      clustering {
        enabled = false
      }
    }

    prometheus.scrape "ai_usage" {
      targets = [{
        __address__ = "127.0.0.1:9188",
      }]
      forward_to = [prometheus.remote_write.central.receiver]
      job_name = "ai-usage"
      scrape_interval = "15s"
    }

    ${lib.optionalString (config.networking.hostName == "habiki") ''
      prometheus.scrape "project_zomboid" {
        targets = [{
          __address__ = "127.0.0.1:9105",
          service     = "project-zomboid",
        }]
        forward_to     = [prometheus.remote_write.central.receiver]
        job_name       = "project-zomboid"
        scrape_interval = "15s"
      }
    ''}

    prometheus.remote_write "central" {
      endpoint {
        url = "http://10.229.10.2:8080/api/v1/push"
      }

      external_labels = {
        cluster = "net",
        host    = "${config.networking.hostName}",
      }
    }

    otelcol.receiver.otlp "ingest" {
      grpc {
        endpoint = "127.0.0.1:4317"
      }

      http {
        endpoint = "127.0.0.1:4318"
      }

      output {
        traces = [otelcol.exporter.otlphttp.tempo.input]
      }
    }

    otelcol.exporter.otlphttp "tempo" {
      client {
        endpoint = "http://127.0.0.1:4318"

        tls {
          insecure             = true
          insecure_skip_verify = true
        }
      }
    }
  '';

  services.alloy = {
    enable = true;
    extraFlags = [
      "--disable-reporting"
      "--server.http.listen-addr=127.0.0.1:12345"
      "--storage.path=/var/lib/alloy/data"
    ];
  };

  systemd.tmpfiles.rules = [
    "d /var/lib/alloy 0750 alloy alloy -"
    "d /var/lib/alloy/data 0750 alloy alloy -"
    "Z /var/lib/alloy - alloy alloy -"
  ];

  systemd.services.alloy.serviceConfig = {
    DynamicUser = lib.mkForce false;
    User = "alloy";
    Group = "alloy";
  };
}
