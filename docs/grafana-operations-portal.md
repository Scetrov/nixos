# Grafana Operations Portal

The Grafana operations portal is managed declaratively from source control.

## Source Of Truth

- Grafana datasources, authentication, and reverse proxy plumbing live in `src/roles/nixos/files/etc/nixos/modules/grafana.nix` and the related NixOS modules that expose Loki, Mimir, Tempo, Pyroscope, and Caddy routes.
- Grafana folders and dashboard resources live in `terraform/grafana.tf`.
- Dashboard JSON lives in `terraform/dashboards` and is the source of truth for the operations portal catalog.
- Service telemetry ownership stays with the service module plus `src/roles/nixos/files/etc/nixos/modules/alloy.nix` and `src/roles/nixos/files/etc/nixos/modules/prometheus.nix`.

For Grafana 13.3 and later, the declarative plugin list explicitly includes the
packaged Loki, Prometheus, Tempo and Pyroscope datasource plugins. This nixpkgs
revision does not package the Pyroscope datasource, so its official
Grafana-signed Linux x86-64 13.0.11 archive is pinned by SHA-256; Grafana's
catalog reports an update on 2026-12-02 and compatibility with Grafana 12.3+.
Without the plugins, Grafana's health endpoint can return success while
queries fail with `Plugin not registered`. Grafana 13.0 keeps the prior
bundled-datasource configuration. During the 2026-12-21 upgrade, isolated
Grafana 13.3 fixtures registered the plugins and the pinned Pyroscope plugin
successfully queried Habiki's Pyroscope. Live datasource verification is
tracked in the [upgrade plan](nixos/26.11/habiki-upgrade-plan.md).

## Tempo version compatibility

`modules/tempo.nix` keeps the Tempo 2.x ingester/compactor configuration for
older packages and uses the Tempo 3.x monolithic backend scheduler, worker and
live-store paths for newer packages. Both paths retain a seven-day block
retention setting. Tempo 3's new state paths are under `/var/lib/tempo`, the
NixOS service's writable state directory; the old ingester block size and
flush-duration settings have no direct equivalent in the migration tool. Alloy
receives OTLP on loopback ports 4317/4318 and exports to Tempo's distinct
loopback HTTP port 14318; Tempo's loopback gRPC receiver is 14317. Caddy's OTLP
route continues to reach Alloy on 4318.

During the 2026-12-21 Habiki upgrade, the initial Tempo 3 start failed because
its old configuration contained removed 2.x fields. The corrected config
passed Tempo's verification and an isolated Alloy-to-Tempo synthetic trace
ingestion/query test; the live repair and production trace verification are tracked in the
[upgrade plan](nixos/26.11/habiki-upgrade-plan.md).

### Tempo checks

Run `python3 -m unittest scripts.tests.test_tempo_configuration -v` for the
Nix-evaluated settings and Alloy wiring checks. Package verification is
explicitly opt-in: `TEMPO_PACKAGE_VERIFY=1 python3 -m unittest
scripts.tests.test_tempo_configuration -v` realizes the Tempo package selected
by `<nixpkgs>`, checks that it matches the evaluated package, and runs its
configuration verifier against both the evaluated configuration and an invalid
control. This check targets Tempo 3; it skips on Tempo 2. Nix may download or
build the package in the store.

On Linux, `TEMPO_INTEGRATION=1 python3 -m unittest
scripts.tests.test_tempo_integration -v` additionally starts that Tempo 3 package
in a disposable user and network namespace, sends an OTLP/HTTP synthetic span,
queries it, requests shutdown (forcing a stop after 15 seconds if necessary),
restarts Tempo, and queries it again. It needs `unshare`,
`ip`, enabled unprivileged user namespaces and Nix tooling. Tempo uses temporary
state and an isolated loopback network; this does not deploy or contact host
services. It checks direct Tempo ingestion and restart recovery, not Alloy,
graceful shutdown, production data, retention over time, or a host deployment. Both opt-in checks
are reported as skipped by default; failures to build, isolate, or verify are
errors when selected.

On 2026-12-23 a synthetic span sent through Habiki's Alloy OTLP endpoint was
retrieved from Tempo before and after an approved Tempo restart. During replay,
Tempo 3.1.1 logged that it removed a live-store WAL block whose metadata file
was missing. The removed block's contents and any historical loss are unknown;
the successful synthetic trace does not prove complete WAL recovery. Investigate
recurrence without deleting WAL data or suppressing replay warnings. Upstream
creates a block directory before writing metadata on a nonempty flush, but the
cause of this particular missing file has not been established. The operator
accepted this residual risk when closing #50; closure does not establish that
all traces survived replay.

## Pyroscope internal gRPC

Pyroscope 2's metastore and query-backend clients target its loopback gRPC
listener on port 4041. Their defaults target port 9095, which is Tempo's gRPC
listener on Habiki and produces `unknown service metastore.v1.CompactionService`
errors. The NixOS configuration sets those addresses explicitly for Pyroscope
2; Pyroscope 1 keeps its previous configuration. An isolated Pyroscope 2
fixture reached readiness with the corrected addresses; live verification is
tracked in the [upgrade plan](nixos/26.11/habiki-upgrade-plan.md).

## Folder Structure

- `Operations / Platform`: shared entrypoints and fleet-wide health dashboards.
- `Operations / Services` (`ops-services`): per-service dashboards, deep links, and the Miniflux and Filebrowser availability alerts.

These are flat folders whose titles contain a literal slash. For Grafana file-provisioned alert rules, use `folder = "Operations \\/ Services";` in Nix so Grafana receives `Operations \/ Services` rather than interpreting the slash as a nested folder path.

## Naming And UID Rules

- Platform dashboard UIDs use the `ops-` prefix.
- New service dashboard UIDs use the `svc-` prefix.
- Existing dashboard UIDs remain unchanged when they are already provisioned or referenced elsewhere.
- File names in `terraform/dashboards` should match the dashboard slug where practical.

## Minimum Observability Contract

- Metrics should expose a stable `service` label and preserve the existing `host` label when the runtime supports per-service scraping.
- Logs should expose stable `service` and `host` labels through Alloy relabeling.
- Traces should emit `service.name` and a host attribute such as `host.name` when the application can send OTLP spans.
- Profiles should use the same service identity as traces when profiling is added.

## Phase-One Signal Coverage

- `dependency-track`: metrics and logs available after Prometheus scrape onboarding; traces and profiles are not yet present.
- `oncall`: logs available now; metrics exporter, traces, and profiles are not yet present.
- `hermes`: logs and external UI available now; metrics, traces, and profiles are not yet present.
- `home-assistant`: logs and authenticated local metrics collection are configured, with retained environmental history in Mimir; see [the service runbook](home-assistant.md). Traces still require independent integration/verification.

## Critical HTTPS readiness coverage

This inventory describes configuration, not verified notification delivery.
Habiki-local checks share Habiki's failure domain and do not prove that LAN or
tailnet clients can connect. Check status and notification evidence separately.

| Service (runbook) | Configured signal and probe location | Missing data and delivery |
| --- | --- | --- |
| [Penpot](penpot.md) | Habiki Blackbox → `https://penpot.net.scetrov.live/readyz`; Prometheus and Grafana evaluate the same signal. | Both rules cover absent samples for five minutes. Grafana targets the `Scetrov` Discord receiver in configuration; firing and recovery delivery were not verified in this inventory. |
| [Filebrowser](filebrowser.md) | Habiki Blackbox → `https://127.0.0.1/health`, using the `files.net.scetrov.live` host and TLS name. | Grafana covers absent data for five minutes and uses the existing notification policy; firing and recovery delivery unverified. |
| [Headscale](headscale.md) | Habiki Blackbox → `https://127.0.0.1:8443/health`, using the `headscale.net.scetrov.live` host and TLS name; separate local metrics scrape. | Prometheus alerts on failed probes for five minutes; no absent-series guard in the edge rule. External delivery unverified. |
| [xRDP CRL](xrdp.md) | Habiki Blackbox → `https://crl.net.scetrov.live/bullit-xrdp.crl`; separate CRL signature and freshness checks. | Prometheus covers absent edge data for five minutes. External delivery unverified. |
| [Authentik](authentik.md#https-readiness-monitoring) | Habiki Blackbox → `https://identity.net.scetrov.live/-/health/ready/`; separate Ansible deployment readiness gate. | The new Grafana rule covers failed or absent probes for five minutes and targets the approved `Scetrov` receiver. Live evaluation verified; notification delivery was not tested. |
| Grafana | Habiki scrapes Grafana on loopback; [Fyne independently probes the private Grafana HTTPS health endpoint](#independent-grafana-monitor). | Fyne alerts on failed or missing probes for five minutes and sends directly to Discord. |
| [Forgejo](forgejo.md) | Habiki Prometheus scrapes private loopback metrics; no edge check for `https://source.net.scetrov.live`. | Prometheus covers failed scrapes for five minutes, not a removed series. External delivery unverified. |
| [Garage](garage-backup-target.md) | Habiki Prometheus scrapes authenticated loopback metrics; no HTTPS probe of the LAN or tailnet S3 ingress. | Prometheus covers failed scrapes for five minutes, not a removed series. External delivery unverified. |

Follow-up rollout (separate from the Authentik pilot): cover Forgejo's private
HTTPS edge first because the metrics-only check misses failures that block
source and recovery access. Then validate Garage's LAN and tailnet S3 ingress
from their respective client networks; keep the loopback metrics and storage
reserve checks, and scope any authenticated S3 read to a separate design with
least-privilege credentials. Recheck external delivery of the existing probes
before adding any duplicate rules.

### Independent Grafana monitor

Fyne runs the existing Nixpkgs Blackbox, Prometheus, and Alertmanager modules
(`grafana-edge-monitor.nix`). Blackbox probes
`https://metrics.net.scetrov.live/grafana/api/health` once a minute via Fyne's
local hostname mapping and direct LAN path. It requires valid TLS, HTTP 200
without redirects, and `database: ok`. This checks the Grafana health path, not
login, WAN or tailnet reachability. No new public route is needed.

`GrafanaEdgeUnavailable` enters firing after five minutes of failed or missing
probe samples. Fyne evaluates locally and sends firing and recovery directly to
the approved Scetrov Discord channel through Alertmanager, not through Grafana
or OnCall. All three listeners are bound to loopback; Alertmanager clustering
is disabled. Monitoring still depends on Fyne and on outbound DNS, HTTPS and
Discord for notifications. It does not monitor Fyne itself.

Apply or rotate the Vault-managed `grafana_oncall_scetrov_discord_webhook` with
`./scripts/play.sh --limit fyne --tags grafana-edge-monitor`. The play exposes
only that credential to this checker. It installs a root-only file and systemd
passes it to Alertmanager with `LoadCredential`; it is not in the Nix store,
rule annotations or scrape URLs. Treat the shared webhook as a send-only secret.
Do not print it or publish the local management ports.

From Fyne, validate the health URL and query
`probe_success{job="grafana-edge"}` on `127.0.0.1:9090` (expected `1`). Check
`prometheus`, `prometheus-blackbox-exporter`, and `alertmanager` service state.
Check Alertmanager's local `/-/ready` and Discord notification success/failure
counters at `127.0.0.1:9093`. For an edge failure, compare the local hostname
mapping, LAN reachability, TLS and the backend health response before changing
ingress. For delivery failure, check Fyne's independent DNS and outbound HTTPS,
then rotate through Vault if the webhook was revoked.

On 2026-12-08, Fyne's targeted deployment succeeded. The real HTTPS probe
returned `probe_success=1`, the Prometheus alert was healthy and inactive, and
only the three loopback listeners were present. An offline `promtool` fixture
using the provisioned rule covered transient, sustained, missing and recovered
samples. A separate test posted a uniquely named firing alert and its recovery
to Fyne's loopback Alertmanager. Its Discord counters recorded one successful
send and no failures for each state. That test exercised direct delivery
without calling Habiki, Grafana, or Authentik; it did not take Grafana offline
or confirm that a human read the messages.

To roll back, remove Fyne's `grafana-edge-monitor.nix` import and rerun the
targeted play. Confirm the listeners have stopped. Remove the root-only deployed
credential through automation when retiring the checker permanently; do not
revoke the shared webhook while other approved workflows use it.

## Nvidia GPU dashboards

The `Nvidia GPU Overview` (`svc-nvidia-gpu-overview`) and `Nvidia GPU Metrics`
(`svc-nvidia-gpu-metrics`) dashboards are adapted from the upstream
[nvidia_gpu_exporter Grafana dashboards](https://github.com/utkuozdemir/nvidia_gpu_exporter/tree/main/docs/grafana)
(gnetId 25547 and 14574). Adaptations from upstream: the datasource picker
variable is replaced by the fixed `mimir` datasource, and the `job`, `node`
and `gpu` variables default to `nvidia_gpu`, `qwen-4090` and the single RTX
4090 UUID on the Windows PC running the exporter. The overview's GPU rows
link into the detail dashboard by UID, so the upstream detail UID must stay
renamed together with the link targets in both files.

The `nvidia_gpu` scrape itself is not yet managed in this repository; it is
surfaced as an ingestion gap until the scrape configuration is codified in
`prometheus.nix` or the Alloy configuration.

## Dashboard semantics and validation

System Resources is now owned by `terraform/grafana.tf` and
`terraform/dashboards/system-resources.json`, not embedded Nix dashboard JSON.
The Grafana module removes the legacy file to avoid duplicate provisioning.
Use Mimir UID `mimir`, derive the `host` dropdown from real host labels, and
filter CPU/memory/disk queries by the selected host rather than instance aliases.
Old acceptance tasks checking for `/etc/grafana/dashboards/system-resources.json`
are superseded by this ownership change; they are not outstanding deployment work.

Platform Hosts Reporting uses active Unix integration scrapes:

```promql
count(count by (host) (up{job="integrations/unix"} == 1))
```

The full-width stack-health row includes Prometheus. The platform overview keeps
CPU and memory pressure alongside house and service signals. CPU occupies the
former root-disk panel's 6-column by 8-row position. Root disk utilization, disk
IOPS/throughput/busy time and network errors/drops are omitted from this overview;
use the System Resources drilldown for detailed host resource investigation.

House panels use retained Home Assistant environmental metrics and reviewed
indoor/outdoor allowlists, not every similarly named sensor. GitHub risk views
distinguish zero findings from unavailable/forbidden/disabled coverage and link
to the repository drilldown. AI quota cards follow the
[freshness/window contract](codex-app-server.md#exporter-and-dashboard-contract).
Project Zomboid is registered in Operations / Services and the service catalog.

Validate JSON and real datasource queries, selected-host isolation, catalog
links and available signal drilldowns before applying through `scripts/tofu.sh`.
For missing traces/profiles, show the gap rather than fabricating coverage.
Dashboard rollback restores source and reapplies through the wrapper; persistent
Mimir/Loki history is not deleted. The old declarative resource-dashboard archive
had four unchecked rollout checks; validate the current OpenTofu-owned dashboard
when changing it rather than treating old checkboxes as proof of live acceptance.

Investigations group recurring logs by source/message, rank actual service
failure above accepted noise, and record the reason and revisit condition for a
deferral. After remediation, verify service health, the original symptom in recent
logs, and its real telemetry path. A passing readiness probe alone is not proof
of authenticated database access or successful application setup.

## Reviewed Noise And Remediation Decisions

### Frontier Indexer database setup failures

- **Status:** active remediation.
- **Affected host/unit:** `habiki`, `podman-frontier-indexer.service`.
- **Decision:** the service now has a declarative database preflight before container startup. The preflight validates the runtime env file, database password file, Podman-network connectivity, and authenticated PostgreSQL access before `podman-frontier-indexer.service` starts.
- **Operator signal:** use the Frontier Indexer service dashboard's `Database Setup Failures (15m)` stat and recent logs panel. Any non-zero value after deployment is an active failure, not accepted noise.

### PCIe AER correctable errors

- **Status:** reviewed, accepted as host-specific hardware/link noise for now.
- **Affected host/device:** `habiki`, root port `0000:00:1c.0` (`8086:9d15`) with child `0000:01:00.0` Intel Wireless 3165 (`8086:3165`).
- **Decision:** no boot mitigation is applied in this change. The events are correctable Physical Layer `RxErr` messages with no fatal or non-fatal AER counters observed. Avoid fleet-wide `pci=noaer` because it would hide future hardware faults.
- **2026-12-23 observation:** two consecutive 24-hour kernel-journal windows contained six and five `RxErr` lines respectively, with no matching wireless disconnect lines. Line counts are not necessarily distinct events, and absence of matching logs does not prove connectivity was unaffected. A vendor-page search result listed the installed firmware version as the latest for the identified model and revision, but direct access to the vendor support page returned HTTP 403, so this has not been independently verified. The separate DMAR warning remains unresolved. The operator accepted these
hardware and firmware risks when closing #53; continue monitoring for symptoms.
- **Revisit condition:** apply a host-specific, reversible boot mitigation only if the errors correlate with device malfunction, suspend/resume instability, or alert fatigue that cannot be addressed in dashboard/query treatment. Roll back by removing the host-specific kernel parameter and rebuilding `habiki`.

### Grafana resource-client warnings

- **Status:** reviewed, accepted as benign Grafana/plugin resource-client noise for now.
- **Affected host/unit:** `habiki`, `grafana.service`.
- **Observed identity:** `subject=user:4 uid=user:bfm92pytdb56od`.
- **Decision:** no log suppression is applied in this change. The warnings do not indicate a failing managed service and are ranked below Frontier Indexer startup failures. Keep them visible in raw logs but separate them from unresolved service failures in operations notes.
- **Revisit condition:** investigate a declarative Grafana/plugin update or configuration fix if the warning volume increases materially, maps to a broken plugin feature, or starts affecting alert quality.
