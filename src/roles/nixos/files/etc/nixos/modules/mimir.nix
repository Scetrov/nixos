{ ... }:

{
  services.mimir = {
    enable = true;
    configuration = {
      memberlist.bind_port = 7947;
      multitenancy_enabled = false;
      usage_stats.enabled = false;
      server = {
        grpc_listen_port = 9097;
        http_listen_address = "0.0.0.0";
        http_listen_port = 8080;
      };
      ingester.ring.replication_factor = 1;
      # Keep dashboard refresh bursts within the shared scheduler budget. The
      # default 16 shards per aggregation can overflow the 100-request limit.
      limits.query_sharding_total_shards = 4;
    };
  };

  networking.firewall.extraCommands = ''
    iptables -A nixos-fw -p tcp -s 10.229.10.1 --dport 8080 -j nixos-fw-accept
    iptables -A nixos-fw -p tcp -s 10.229.10.10 --dport 8080 -j nixos-fw-accept
  '';
}
