{
  config,
  lib,
  pkgs,
  ...
}:

let
  # This nixpkgs revision packages the Pyroscope app but not its split
  # datasource. Pin Grafana's signed x86_64 datasource release.
  pyroscopeDatasource = pkgs.grafanaPlugins.grafanaPlugin {
    pname = "grafana-pyroscope-datasource";
    version = "13.0.11";
    packages."linux-amd64" = {
      url = "https://grafana.com/api/plugins/grafana-pyroscope-datasource/versions/13.0.11/download?os=linux&arch=amd64";
      hash = "sha256-WKOldM5AX1MiP1MQRlGbqxqc8hA7U36yLsJoBjHX2bw=";
    };
    meta = {
      description = "Grafana Pyroscope datasource";
      license = lib.licenses.agpl3Only;
    };
  };
in
{
  age.secrets.grafana_authentik_client_id.file = /root/secrets/grafana_authentik_client_id.age;
  age.secrets.grafana_authentik_client_secret.file = /root/secrets/grafana_authentik_client_secret.age;
  age.secrets.grafana_renderer_environment = {
    file = /root/secrets/grafana_renderer_environment.age;
    mode = "0400";
  };
  age.secrets.grafana_secret_key = {
    file = /root/secrets/grafana_secret_key.age;
    owner = "grafana";
    group = "grafana";
    mode = "0400";
  };

  # Grafana 13 no longer supports the legacy renderer plugin. The native
  # NixOS service runs a Chromium-backed renderer on loopback only; Nixpkgs
  # pins both its source and vendored Go dependencies with SHA256 hashes.
  services.grafana-image-renderer = {
    enable = true;
    settings.server.addr = "127.0.0.1:18081";
  };

  systemd.services.grafana-image-renderer = {
    restartTriggers = [ config.age.secrets.grafana_renderer_environment.file ];
    serviceConfig.EnvironmentFile = config.age.secrets.grafana_renderer_environment.path;
  };

  services.grafana = {
    enable = true;
    declarativePlugins =
      (with pkgs.grafanaPlugins; [
        grafana-lokiexplore-app
        grafana-metricsdrilldown-app
        grafana-oncall-app
        grafana-pyroscope-app
      ])
      # Grafana 13.3 packages the built-in datasource plugins separately.
      ++ lib.optionals (lib.versionAtLeast config.services.grafana.package.version "13.3") (
        with pkgs.grafanaPlugins;
        [
          loki
          prometheus
          tempo
          pyroscopeDatasource
        ]
      );
    settings = {
      analytics = {
        check_for_plugin_updates = false;
        reporting_enabled = false;
      };
      # The OnCall app backend uses its own Grafana-managed service account.
      auth.managed_service_accounts_enabled = true;
      feature_toggles.enable = "externalServiceAccounts accessControlOnCall";
      log.mode = "console";
      metrics.enabled = true;
      rendering = {
        server_url = "http://127.0.0.1:18081/render";
        # The browser must use the same origin as the authenticated tile route;
        # a localhost callback bypasses Caddy and returns 404 for map tiles.
        callback_url = "https://metrics.net.scetrov.live/grafana/";
        concurrent_render_request_limit = 1;
      };
      security = {
        cookie_secure = true;
        disable_gravatar = true;
        secret_key = "$__file{${config.age.secrets.grafana_secret_key.path}}";
      };
      server = {
        domain = "metrics.net.scetrov.live";
        enable_gzip = true;
        http_addr = "0.0.0.0";
        http_port = 3005;
      };
      users = {
        allow_sign_up = false;
        default_theme = "system";
      };
    };
    provision = {
      datasources.settings = {
        apiVersion = 1;
        datasources = [
          {
            access = "proxy";
            editable = false;
            isDefault = true;
            name = "Mimir";
            type = "prometheus";
            uid = "mimir";
            url = "http://127.0.0.1:8080/prometheus";
            jsonData = {
              httpMethod = "POST";
              timeInterval = "15s";
            };
          }
          {
            access = "proxy";
            editable = false;
            name = "Prometheus";
            type = "prometheus";
            uid = "prometheus";
            url = "http://127.0.0.1:9090";
            jsonData = {
              httpMethod = "POST";
              timeInterval = "15s";
            };
          }
          {
            access = "proxy";
            editable = false;
            name = "Loki";
            type = "loki";
            uid = "loki";
            url = "http://127.0.0.1:3100";
          }
          {
            access = "proxy";
            editable = false;
            name = "Tempo";
            type = "tempo";
            uid = "tempo";
            url = "http://127.0.0.1:3200";
            jsonData = {
              httpMethod = "POST";
              nodeGraph.enabled = true;
              search.hide = false;
              serviceMap.datasourceUid = "mimir";
              tracesToLogs = {
                datasourceUid = "loki";
                mapTagNamesEnabled = true;
                spanEndTimeShift = "1m";
                spanStartTimeShift = "1m";
              };
              tracesToMetrics = {
                datasourceUid = "mimir";
                spanEndTimeShift = "1m";
                spanStartTimeShift = "1m";
              };
            };
          }
          {
            access = "proxy";
            editable = false;
            name = "Pyroscope";
            type = "grafana-pyroscope-datasource";
            uid = "pyroscope";
            url = "http://127.0.0.1:4040";
          }
        ];
      };
      alerting.rules.settings = {
        apiVersion = 1;
        groups = [
          {
            orgId = 1;
            name = "Authentik availability";
            folder = "Operations \\/ Services";
            interval = "60s";
            rules = [
              {
                uid = "authentik-edge-unavailable";
                title = "AuthentikEdgeUnavailable";
                condition = "B";
                for = "5m";
                noDataState = "Alerting";
                execErrState = "Alerting";
                labels = {
                  severity = "critical";
                  service = "authentik";
                  host = "habiki";
                };
                annotations = {
                  summary = "Authentik HTTPS readiness failed or could not be checked for five minutes";
                  description = "Check https://identity.net.scetrov.live/-/health/ready/ from the client LAN, then check DNS, Caddy, Authentik and PostgreSQL. If HTTPS works, inspect the authentik-edge scrape and Blackbox exporter.";
                  runbook_url = "https://github.com/Scetrov/nixos/blob/main/docs/authentik.md#https-readiness-monitoring";
                };
                notification_settings.receiver = "Scetrov";
                data = [
                  {
                    refId = "A";
                    datasourceUid = "prometheus";
                    relativeTimeRange = {
                      from = 600;
                      to = 0;
                    };
                    model = {
                      refId = "A";
                      # 0 = ready; 1 = failed or absent, with one stable alert instance.
                      expr = ''1 - (min(probe_success{job="authentik-edge",service="authentik"}) or vector(0))'';
                      instant = true;
                      range = false;
                      intervalMs = 1000;
                      maxDataPoints = 43200;
                    };
                  }
                  {
                    refId = "B";
                    datasourceUid = "__expr__";
                    relativeTimeRange = {
                      from = 0;
                      to = 0;
                    };
                    model = {
                      refId = "B";
                      type = "math";
                      expression = "$A > 0";
                    };
                  }
                ];
              }
            ];
          }
        ];
      };
      dashboards.settings = {
        apiVersion = 1;
        providers = [
          {
            name = "System Resources";
            options.path = "/etc/grafana/dashboards";
          }
        ];
      };
    };
  };

  systemd.services.grafana = {
    restartTriggers = [
      config.age.secrets.grafana_authentik_client_id.file
      config.age.secrets.grafana_authentik_client_secret.file
      config.age.secrets.grafana_renderer_environment.file
    ];
    environment = {
      GF_AUTH_GENERIC_OAUTH_ENABLED = "true";
      GF_AUTH_GENERIC_OAUTH_NAME = "authentik";
      GF_AUTH_GENERIC_OAUTH_SCOPES = "openid profile email entitlements";
      GF_AUTH_GENERIC_OAUTH_AUTH_URL = "https://identity.net.scetrov.live/application/o/authorize/";
      GF_AUTH_GENERIC_OAUTH_TOKEN_URL = "https://identity.net.scetrov.live/application/o/token/";
      GF_AUTH_GENERIC_OAUTH_API_URL = "https://identity.net.scetrov.live/application/o/userinfo/";
      GF_AUTH_SIGNOUT_REDIRECT_URL = "https://identity.net.scetrov.live/application/o/grafana/end-session/";
      GF_AUTH_OAUTH_AUTO_LOGIN = "true";
      GF_AUTH_GENERIC_OAUTH_ROLE_ATTRIBUTE_PATH = "contains(entitlements[*], 'Grafana Admins') && 'Admin' || contains(entitlements[*], 'Grafana Editors') && 'Editor' || 'Viewer'";
      GF_SERVER_ROOT_URL = "https://metrics.net.scetrov.live/grafana";
      GF_SERVER_SERVE_FROM_SUB_PATH = "true";
    };
    serviceConfig.EnvironmentFile = [
      "/run/agenix/grafana_authentik_client_id"
      "/run/agenix/grafana_authentik_client_secret"
      config.age.secrets.grafana_renderer_environment.path
    ];
  };

  system.activationScripts.grafanaDashboardCleanup.text = ''
    rm -f /etc/grafana/dashboards/system-resources.json
  '';

  systemd.tmpfiles.rules = [
    "d /etc/grafana/provisioning/plugins 0750 grafana grafana - -"
    "L+ /etc/grafana/provisioning/plugins/oncall.yaml - - - - ${pkgs.writeText "oncall.yaml" ''
      apiVersion: 1
      apps:
        - type: grafana-lokiexplore-app
          disabled: false
        - type: grafana-metricsdrilldown-app
          disabled: false
        - type: grafana-oncall-app
          disabled: false
    ''}"
    "d /etc/grafana/dashboards 0750 grafana grafana - -"
  ];
}
