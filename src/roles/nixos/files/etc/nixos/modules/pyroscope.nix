{ lib, pkgs, ... }:

let
  settingsFile = (pkgs.formats.yaml { }).generate "pyroscope.yaml" (
    {
      target = "all";
      multitenancy_enabled = false;
      analytics.reporting_enabled = false;
      api."base-url" = "https://metrics.net.scetrov.live/pyroscope";
      server = {
        http_listen_address = "0.0.0.0";
        http_listen_port = 4040;
        grpc_listen_address = "0.0.0.0";
        grpc_listen_port = 4041;
      };
      memberlist.bind_port = 7948;
      ingester.lifecycler.ring.kvstore.store = "inmemory";
      distributor.ring.kvstore.store = "inmemory";
      storage = {
        backend = "filesystem";
        filesystem.dir = "/var/lib/pyroscope/storage";
      };
      pyroscopedb.data_path = "/var/lib/pyroscope/db";
    }
    // lib.optionalAttrs (lib.versionAtLeast pkgs.pyroscope.version "2.0") {
      # Pyroscope 2's internal clients otherwise default to localhost:9095,
      # which is Tempo's gRPC listener rather than Pyroscope's 4041 listener.
      metastore.address = "127.0.0.1:4041";
      query_backend.address = "127.0.0.1:4041";
    }
  );
in
{
  environment.systemPackages = [ pkgs.pyroscope ];

  systemd.services.pyroscope = {
    description = "Grafana Pyroscope";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      DynamicUser = true;
      ExecStart = "${pkgs.pyroscope}/bin/pyroscope -config.file=${settingsFile}";
      NoNewPrivileges = true;
      ProtectSystem = "strict";
      Restart = "always";
      StateDirectory = "pyroscope";
      WorkingDirectory = "/var/lib/pyroscope";
    };
  };
}
