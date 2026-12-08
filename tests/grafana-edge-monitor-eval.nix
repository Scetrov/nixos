# Evaluate the independent monitor without credentials or Habiki modules.
let
  evaluated = import <nixpkgs/nixos/lib/eval-config.nix> {
    system = "x86_64-linux";
    modules = [
      ../src/roles/nixos/files/etc/nixos/modules/grafana-edge-monitor.nix
      { system.stateVersion = "26.05"; }
    ];
  };
  cfg = evaluated.config;
  prom = cfg.services.prometheus;
  am = prom.alertmanager;
  box = prom.exporters.blackbox;
  scrape = builtins.head prom.scrapeConfigs;
in
assert prom.enable && am.enable && box.enable;
assert prom.listenAddress == "127.0.0.1";
assert am.listenAddress == "127.0.0.1" && !am.openFirewall;
assert box.listenAddress == "127.0.0.1" && !box.openFirewall;
assert am.extraFlags == [ "--cluster.listen-address=" ];
assert prom.remoteWrite == [ ];
assert
  (builtins.head (builtins.head prom.alertmanagers).static_configs).targets == [ "127.0.0.1:9093" ];
assert scrape.params.target == [ "https://metrics.net.scetrov.live/grafana/api/health" ];
assert (builtins.head scrape.static_configs).targets == [ "127.0.0.1:9115" ];
assert (builtins.head (builtins.head am.configuration.receivers).discord_configs).send_resolved;
{
  inherit (prom) rules;
  alertmanager = am.configuration;
  blackbox = box.configFile;
}
