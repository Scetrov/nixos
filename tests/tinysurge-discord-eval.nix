{
  enable ? true,
}:
let
  evaluated = import <nixpkgs/nixos/lib/eval-config.nix> {
    system = "x86_64-linux";
    modules = [
      ../src/roles/nixos/files/etc/nixos/modules/tinysurge-discord.nix
      ({ lib, ... }: {
        options.age.secrets = lib.mkOption {
          default = { };
          type = lib.types.attrsOf (
            lib.types.submodule (
              { name, ... }: {
                options.file = lib.mkOption { type = lib.types.path; };
                options.path = lib.mkOption {
                  type = lib.types.str;
                  default = "/run/agenix/${name}";
                };
              }
            )
          );
        };
        config = {
          system.stateVersion = "26.05";
          scetrov.services.tinysurge-discord.enable = enable;
          services.prometheus.enable = true;
        };
      })
    ];
  };
  cfg = evaluated.config;
  containers = cfg.virtualisation.oci-containers.containers;
  jobs = builtins.filter (
    job: job.job_name == "tinysurge-discord"
  ) cfg.services.prometheus.scrapeConfigs;
in
assert (builtins.hasAttr "tinysurge-discord" containers) == enable;
assert (builtins.hasAttr "tinysurge_discord_env" cfg.age.secrets) == enable;
assert (builtins.length jobs == (if enable then 1 else 0));
if enable then
  assert containers.tinysurge-discord.environment.MINIFLUX_MARK_AS_READ == "true";
  assert containers.tinysurge-discord.environment.OG_ALLOW_PRIVATE_NETWORKS == "false";
  assert containers.tinysurge-discord.environment.METRICS_LISTEN_ADDR == "127.0.0.1:19102";
  assert containers.tinysurge-discord.environmentFiles == [ "/run/agenix/tinysurge_discord_env" ];
  true
else
  true
