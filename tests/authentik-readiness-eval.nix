# Secret-free evaluation of the provisioned scrape and Grafana rule.
let
  modules = ../src/roles/nixos/files/etc/nixos/modules;
  evaluated = import <nixpkgs/nixos/lib/eval-config.nix> {
    system = "x86_64-linux";
    modules = [
      (modules + "/prometheus.nix")
      (modules + "/grafana.nix")
      ({ lib, ... }: {
        options.age.secrets = lib.mkOption {
          type = lib.types.attrsOf lib.types.attrs;
        };
        config = {
          age.secrets =
            lib.genAttrs
              [
                "grafana_authentik_client_id"
                "grafana_authentik_client_secret"
                "grafana_renderer_environment"
                "grafana_secret_key"
              ]
              (name: {
                path = "/run/agenix/${name}";
              });
          system.stateVersion = "26.05";
        };
      })
    ];
  };
  cfg = evaluated.config.services;
  lib = evaluated.pkgs.lib;
  probe = lib.findSingle (
    job: job.job_name == "authentik-edge"
  ) null null cfg.prometheus.scrapeConfigs;
  group = lib.findSingle (
    g: g.name == "Authentik availability"
  ) null null cfg.grafana.provision.alerting.rules.settings.groups;
  rule = lib.findSingle (r: r.uid == "authentik-edge-unavailable") null null group.rules;
  query = builtins.head rule.data;
  condition = builtins.elemAt rule.data 1;
in
assert probe.scrape_interval == "60s";
assert probe.metrics_path == "/probe";
assert probe.params.module == [ "authentik_https" ];
assert
  (builtins.head probe.static_configs).targets
  == [ "https://identity.net.scetrov.live/-/health/ready/" ];
assert (builtins.head probe.static_configs).labels.service == rule.labels.service;
assert group.interval == "60s";
assert rule.for == "5m";
assert rule.notification_settings.receiver == "Scetrov";
assert rule.noDataState == "Alerting" && rule.execErrState == "Alerting";
assert rule.condition == condition.refId && condition.model.expression == "$A > 0";
assert query.refId == "A" && query.datasourceUid == "prometheus" && query.model.instant;
{
  inherit rule;
  interval = group.interval;
}
