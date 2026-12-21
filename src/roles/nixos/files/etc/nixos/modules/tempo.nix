{ lib, pkgs, ... }:

{
  services.tempo = {
    enable = true;
    settings = {
      multitenancy_enabled = false;
      server = {
        http_listen_address = "127.0.0.1";
        http_listen_port = 3200;
      };
      distributor.receivers.otlp.protocols = {
        # Alloy owns the standard OTLP ports; Tempo listens on private backend ports.
        grpc.endpoint = "127.0.0.1:14317";
        http.endpoint = "127.0.0.1:14318";
      };
      metrics_generator = {
        registry.external_labels = {
          cluster = "net";
          host = "habiki";
        };
        storage.path = "/var/lib/tempo/generator/wal";
      };
      overrides.defaults.metrics_generator.processors = [
        "service-graphs"
        "span-metrics"
      ];
      storage.trace = {
        backend = "local";
        local.path = "/var/lib/tempo/blocks";
        wal.path = "/var/lib/tempo/wal";
      };
      usage_report.reporting_enabled = false;
    }
    // (
      if lib.versionOlder pkgs.tempo.version "3.0" then
        {
          ingester = {
            max_block_bytes = 104857600;
            max_block_duration = "5m";
          };
          compactor.compaction = {
            block_retention = "168h";
            compacted_block_retention = "1h";
          };
        }
      else
        {
          # Tempo 3 replaces ingesters and the compactor with in-process backend
          # scheduler/worker components in monolithic mode.
          backend_scheduler = {
            local_work_path = "/var/lib/tempo/backend-scheduler";
            provider.compaction.compaction.block_retention = "168h";
          };
          backend_worker.compaction.block_retention = "168h";
          live_store = {
            shutdown_marker_dir = "/var/lib/tempo/live-store/shutdown-marker";
            wal.path = "/var/lib/tempo/live-store/wal";
          };
        }
    );
  };
}
