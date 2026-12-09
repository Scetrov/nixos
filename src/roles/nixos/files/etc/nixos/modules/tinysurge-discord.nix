{ config, lib, ... }:
let
  cfg = config.scetrov.services.tinysurge-discord;
in
{
  options.scetrov.services.tinysurge-discord.enable = lib.mkEnableOption "Miniflux to Discord bot";

  config = lib.mkIf cfg.enable {
    age.secrets.tinysurge_discord_env.file = /root/secrets/tinysurge_discord_env.age;

    virtualisation.oci-containers.containers.tinysurge-discord = {
      image = "ghcr.io/scetrov/tinysurge-discord:0.1.0@sha256:71be5bb4d646ac5f731d7658c65a0982bacdf0ac2ceda3f29d6db06b950eac1a";
      autoStart = true;
      environmentFiles = [ config.age.secrets.tinysurge_discord_env.path ];
      environment = {
        MINIFLUX_BASE_URL = "http://127.0.0.1:8091";
        MINIFLUX_MARK_AS_READ = "true";
        METRICS_LISTEN_ADDR = "127.0.0.1:19102";
        OG_ALLOW_PRIVATE_NETWORKS = "false";
      };
      extraOptions = [
        "--network=host"
        "--cap-drop=all"
        "--security-opt=no-new-privileges"
        "--read-only"
      ];
    };

    systemd.services.podman-tinysurge-discord.restartTriggers = [
      config.age.secrets.tinysurge_discord_env.file
    ];

    services.prometheus.scrapeConfigs = lib.mkIf config.services.prometheus.enable [
      {
        job_name = "tinysurge-discord";
        scrape_interval = "60s";
        static_configs = [
          {
            targets = [ "127.0.0.1:19102" ];
            labels.service = "tinysurge-discord";
          }
        ];
      }
    ];
  };
}
