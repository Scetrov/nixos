{ pkgs, ... }:

let
  endpoint = "https://metrics.net.scetrov.live/grafana/api/health";
in
{
  services.prometheus = {
    enable = true;
    listenAddress = "127.0.0.1";
    retentionTime = "2d";
    globalConfig = {
      scrape_interval = "60s";
      evaluation_interval = "60s";
    };
    exporters.blackbox = {
      enable = true;
      listenAddress = "127.0.0.1";
      configFile = pkgs.writeText "grafana-edge-blackbox.yml" ''
        modules:
          grafana_health:
            prober: http
            timeout: 10s
            http:
              preferred_ip_protocol: ip4
              ip_protocol_fallback: false
              fail_if_not_ssl: true
              valid_status_codes: [200]
              follow_redirects: false
              fail_if_body_not_matches_regexp:
                - '"database"\s*:\s*"ok"'
      '';
    };
    scrapeConfigs = [
      {
        job_name = "grafana-edge";
        metrics_path = "/probe";
        params = {
          module = [ "grafana_health" ];
          target = [ endpoint ];
        };
        static_configs = [
          {
            targets = [ "127.0.0.1:9115" ];
            labels.instance = endpoint;
          }
        ];
      }
    ];
    rules = [
      ''
        groups:
          - name: grafana-edge
            rules:
              - alert: GrafanaEdgeUnavailable
                expr: (min(probe_success{job="grafana-edge"}) or vector(0)) != 1
                for: 5m
                labels:
                  service: grafana
                  monitor: fyne
                  severity: critical
                annotations:
                  summary: Grafana HTTPS health failed or could not be checked from Fyne
                  description: Check Habiki reachability, Caddy, and Grafana. If the HTTPS health endpoint works, check the local Blackbox exporter and Prometheus on Fyne.
                  runbook_url: https://github.com/Scetrov/nixos/blob/main/docs/grafana-operations-portal.md#independent-grafana-monitor
      ''
    ];
    alertmanagers = [ { static_configs = [ { targets = [ "127.0.0.1:9093" ]; } ]; } ];
    alertmanager = {
      enable = true;
      listenAddress = "127.0.0.1";
      extraFlags = [ "--cluster.listen-address=" ];
      configuration = {
        route = {
          receiver = "scetrov-discord";
          group_by = [
            "alertname"
            "service"
          ];
          group_wait = "15s";
          group_interval = "1m";
          repeat_interval = "4h";
        };
        receivers = [
          {
            name = "scetrov-discord";
            discord_configs = [
              {
                webhook_url_file = "/run/credentials/alertmanager.service/discord-webhook";
                send_resolved = true;
              }
            ];
          }
        ];
      };
    };
  };

  systemd.services.alertmanager.serviceConfig.LoadCredential =
    "discord-webhook:/var/lib/grafana-edge-monitor/discord-webhook";
}
