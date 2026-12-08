{ config, lib, ... }:
let
  enabled = config.scetrov.services.penpot.enable;
  uid = "penpot-edge-unavailable";
in
{
  config = lib.mkIf config.services.grafana.enable {
    services.grafana.provision.alerting.rules.settings = {
      apiVersion = 1;
      deleteRules = lib.optional (!enabled) {
        orgId = 1;
        inherit uid;
      };
      groups = lib.optional enabled {
        orgId = 1;
        name = "Penpot availability";
        folder = "Operations \\/ Services";
        interval = "60s";
        rules = [
          {
            inherit uid;
            title = "PenpotEdgeUnavailable";
            condition = "B";
            for = "5m";
            noDataState = "Alerting";
            execErrState = "Alerting";
            labels = {
              severity = "critical";
              service = "penpot";
              host = "habiki";
            };
            annotations = {
              summary = "Penpot HTTPS readiness failed or could not be checked for five minutes";
              description = "Check Caddy, the frontend, and Podman's forwarding for 127.0.0.1:9011. A stale DNAT rule can shadow the live frontend. See docs/penpot.md.";
            };
            # Route only this rule to the existing Discord receiver.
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
                  # 0 = ready; 1 = failed or missing, with stable labels on recovery.
                  expr = ''1 - (min(probe_success{job="penpot-edge"}) or vector(0))'';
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
      };
    };
  };
}
