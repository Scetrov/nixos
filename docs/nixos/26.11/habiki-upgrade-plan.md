# Habiki: NixOS 26.05 → 26.11 upgrade plan

**Status: 26.11 activated on 2026-12-21; Tempo, Pyroscope, the trace pipeline and Grafana's Loki/Prometheus/Tempo datasources are healthy. Grafana's Pyroscope datasource plugin is missing; a correction is prepared but not yet deployed. No reboot or VM rehearsal has been performed.** This covers the host OS upgrade and its effects on existing services, not unrelated application upgrades or a permanent backup service. Unchecked boxes remain unverified, not claims of completion. The operator accepted a best-effort encrypted backup without restore testing; the Hermes and Forgejo mirror gaps are noted below. Console access is available according to the operator, but its practical recovery path remains untested.

## Baseline and scope

On 2026-12-20 a read-only check reported Habiki running `26.05.16147.048a61b1bf7f`, system profile `system-1219-link`, `systemctl is-system-running` = `running`, no failed units, and approximately 2.6 TB free on the root filesystem. These observations expire: recapture them before the change. The repository inventory now sets Habiki to 26.11, x86, with install/state version 24.11. Fyne is already on 26.11. Do not change `system.stateVersion` merely to upgrade.

Habiki owns shared DNS, Caddy, Authentik, PostgreSQL and OpenTofu state, Grafana/observability, and stateful applications. A NixOS switch affects the **whole** checked-out host configuration even when an Ansible tag is narrow. See [maintenance](../../maintenance.md), [Penpot](../../penpot.md), [Forgejo](../../forgejo.md), and [Grafana operations](../../grafana-operations-portal.md).

## 1. Inventory and recovery coverage

- [ ] Agree who owns the window, RPO, RTO, backup storage, encryption keys and rollback decision. Confirm capacity for full backups, cold copies, both Nix closures, an isolated restore, and growth. A copy on Habiki's root disk is not protection against host or disk loss. Choose an independent, encrypted destination and verify access and restore keys without depending on Habiki or its Authentik.
- [ ] Inventory the **live** host, not just IaC: filesystems and mounts, systemd services and timers, native service state, rootful and rootless Podman containers, named volumes and bind mounts, databases and all database names/roles/extensions, object stores, user homes, persistent credentials, host and service keys, certificates, and data on other disks. Compare with the evaluated NixOS configuration and service runbooks. Review both root and service-user container contexts with appropriate authorised access. Record paths, owners, dependencies, size, sensitivity, writer/quiesce method, backup method, restore test and RPO for every item in a private manifest. Do not put secrets, database dumps or sensitive manifests in Git.
- [ ] Classify each item as backed up, reproducible from a specific verified IaC/secrets source, or explicitly approved for loss. IaC definitions alone do not reproduce databases, externally configured resources, application uploads, identities or data. Explicitly account for monitoring history and caches; do not silently exclude data because it is large. Reconcile the inventory against actual mount and volume listings and obtain owner sign-off on every exclusion.
- [ ] Include at minimum: Authentik database **including the OpenTofu state database**, roles and extensions, and `/var/lib/authentik`; Dependency-Track database and data under `/var/lib/dependency-track`; OnCall PostgreSQL and Redis named volumes and `/var/lib/oncall`; Penpot and Forgejo (below); Immich database and photo/library storage; Miniflux database and subscriptions; Headscale database and keys; Home Assistant and Matter state; Garage metadata **and** data; Hermes workspace and named volumes; Grafana configuration/state; Loki, Tempo, Mimir, Prometheus and Pyroscope data; user and Syncthing data; Caddy/ACME state; and system/SSH and service identity material. This is a starting list, not an assertion of complete live coverage. Resolve actual paths, native versus container databases, shared databases and any remote data during inventory.
- [ ] Verify recovery of Ansible Vault/Agenix material, backup encryption keys and any non-IaC secrets from an independent secure location; avoid copying ephemeral decrypted secrets unnecessarily. Preserve permissions, ownership, ACLs, xattrs and symlinks as applicable. Encrypt in transit and at rest, restrict access and retention, and avoid logging credentials.

### Consistent backup and restore

- [ ] Choose established backup tooling already available and suitable for the selected destination; record exact tool/version and restore commands after testing. Do not build custom backup infrastructure just for this upgrade. Prepare declarative, reviewable automation where changes to infrastructure are needed; no production backup or service stop is authorised by this plan.
- [ ] For each PostgreSQL instance, document version, databases, roles, extensions and consistency requirements; create a verified logical backup including globals, plus a coordinated stopped/cold copy where required for major upgrades. Capture all related application files at the same quiesced point. Use service-supported backup/export mechanisms for live databases rather than copying active database files. Stop writers or use application-consistent snapshots with a documented consistency boundary; include SQLite WAL/SHM state correctly or use a consistent SQLite backup. Treat Garage metadata and objects as a coordinated set. Record start/end, recovery point, checksums, sizes and backup/tool versions in the private manifest.
- [ ] Restore **all recovery-critical datasets**, including Penpot and Forgejo, to a disposable isolated environment using the documented procedure and matching versions/credentials. Check database integrity, roles/extensions, representative records and files, ownership and application-level access. Verify the independent backup is readable and complete; an archive listing or checksum alone is not a restore test. Record duration against the agreed RTO and any data-gap against the RPO. Block the upgrade on missing or untested recovery-critical data.
- [ ] Preserve the currently booted generation and required closure with an appropriate GC root, and confirm old binaries/images remain available. The historical `/var/lib/component-upgrade/20261014T175136` and the PG16→17/Redis rollback path in [maintenance](../../maintenance.md) are **not** a current backup or a general-purpose 26.11 rollback. Never start older PostgreSQL or application binaries on data migrated by newer versions without proving compatibility; restore matching data or forward-repair under an approved recovery decision.

### Penpot and Forgejo: explicit backup gates

- [ ] **Penpot:** inventory `/var/lib/penpot`, including PostgreSQL data, asset files, configuration and credentials; verify the actual configured paths and any named volumes. Quiesce backend/exporter/MCP writers, coordinate a database-consistent dump (and cold database copy if required) with assets, then resume services. Restore to an isolated instance with matching images, network isolation and test credentials; authenticate using a safe lab method and open a representative project, page and uploaded asset. The current [Penpot runbook](../../penpot.md) explicitly records no backup/restore path; do not claim this gap closed until the independent restore passes.
- [ ] **Forgejo:** stop writers and take a consistent copy of `/var/lib/forgejo` including its SQLite database, repositories, attachments and service SSH host key, preserving metadata. Restore in isolation with matching Forgejo version; check database integrity, browse a representative repository and attachment, and perform a local clone. Do not expose the restored host key or send production webhooks. The [Forgejo runbook](../../forgejo.md) does not promise formal backups.
- [ ] Document where the encrypted copies reside, retention, private manifest, test results and owner sign-off. Update the owning service runbooks only once an actual tested backup/recovery capability exists; do not imply an ongoing backup service from a one-off upgrade copy.

## 2. Review the exact 26.11 inputs

- [ ] Record the repository commit, working-tree status, rendered Habiki configuration, active generation and booted kernel, root channel URLs and resolved revisions/hashes, all imported/fetched inputs, image digests, relevant secrets sources, and enabled services. Compare the planned configuration against the **running** system, not merely the previous Git commit. Protect any sensitive evaluation output.
- [ ] Capture the exact target channel revision/store path and content hash plus all other fetched inputs; evaluate and build the Habiki configuration against these reviewed inputs without switching production. Compare system closures and package versions, kernel/bootloader, systemd, Nix, Podman, networking/firewall/DNS, Caddy, database engines, storage formats and each enabled application's binaries/images. Investigate removals, renamed options, defaults, activation scripts and data migrations. An evaluation or build passing does not establish runtime compatibility.
- [ ] Review the [NixOS 26.11 release notes](https://nixos.org/manual/nixos/stable/release-notes#sec-release-26.11), especially backward incompatibilities, and the linked Nixpkgs notes, against the **actual enabled modules**. The release notes say PostgreSQL 18 is the default for new installations with `system.stateVersion >= 26.11`; this does not by itself establish a Habiki database upgrade. Verify effective versions and container images individually. Check relevant upstream service migration notes for every changed stateful component.
- [ ] Document each material change, affected service, migration/rollback compatibility, test and owner decision in a private or non-sensitive review record. Confirm Fyne's independent DNS works before any Habiki interruption. Resolve any unreviewed drift and re-review if inputs, repository, rendered configuration or image digests change between rehearsal and deployment. The existing channel task runs `nix-channel --update`; ensure the actual deployment uses the exact reviewed inputs or re-evaluate the resulting drift and stop before activation. Do not assume a moving channel is pinned.

## 3. Isolated VM rehearsal

- [ ] Use existing NixOS/QEMU tooling and a suitable x86_64 lab host with explicit capacity and authorisation. The repository's `nixos-upgrade-rehearsal` skill is **Fyne-specific** and prohibits substituting Habiki; do not run its profile against Habiki. Reuse standard tooling before proposing bespoke automation. If existing tools cannot exercise the required lifecycle, agree the gap and maintenance cost before building new infrastructure.
- [ ] Build a Habiki-derived lab configuration against captured 26.05 and exact reviewed 26.11 inputs. Isolate network and storage: no production IPs, routes, DNS, SSO, webhooks, outbound notifications, real certificates, shared writable mounts, OpenTofu backend or automatic jobs. Use synthetic secrets, test identities and disposable restored datasets only when authorised and safe. Disable external integrations before first boot. Never connect a restore to production writers.
- [ ] Start with a fresh baseline disk; verify 26.05 boot, service dependencies and selected synthetic user journeys. Snapshot the powered-off baseline. Upgrade, verify the running target, cold boot the target and rerun tests. Then roll back using the retained generation **and compatible isolated data**, cold boot and repeat checks. Record build inputs, versions, timestamps, each pass/failure and logs; a failure blocks sign-off. Repeat on a fresh baseline after fixes.
- [ ] Separately rehearse restoration of the encrypted backups, including Penpot, Forgejo, Authentik/OpenTofu state and other recovery-critical datasets. Record what was tested, results, restore duration and limitations. A VM cannot prove physical firmware, boot device, actual NICs, production integrations, full performance or failover. Resolve these with separate checks and console recovery planning.

## 4. Console, window and rollback

- [ ] Operator confirms available console can reach firmware/boot menu and operate the previous NixOS generation; record device and recovery contacts privately. Do not reboot merely to test access without a separate approved window. Confirm the retained generation and closure exist and will survive garbage collection.
- [ ] Agree downtime, communication, a named decision-maker, maximum outage, rollback deadline, acceptable data loss and change freeze. Capture a fresh final consistent backup after writers are quiesced, verify it against the RPO and retain the pre-change evidence. Freeze unrelated changes and stop if reviewed inputs drift.
- [ ] Define rollback decision points before activating. If no persistent migrations occurred, select or switch back to the verified previous generation and verify services. If data changed incompatibly, stop writers and recover **matching application/database versions and the coordinated data set**, or agree forward repair; quantify data written since the backup before restoring. Retain failed state for diagnosis, and obtain explicit approval before destructive restore. Confirm both reboot and console paths and test relevant checks again after any rollback.
- [ ] Only after all gates and explicit deployment approval, use the repository's targeted Ansible automation for Habiki; inspect its channel update and rebuild behavior before execution. Do not use OpenTofu directly: any necessary OpenTofu operation uses `scripts/tofu.sh`. This document does not authorise deployment, data deletion or external changes.

## 5. Post-upgrade acceptance checklist

The executing agent records timestamp, command or test, expected versus actual result, and pass/fail for each item in a protected change record. Compare with a captured pre-upgrade baseline; lack of data is **not** a pass. Run checks after activation **and again after a planned cold reboot**, within the agreed window. Obtain owner confirmation for workflows requiring human credentials. Stop and apply the agreed decision criteria on failed critical checks.

- [ ] **Host:** report `nixos-version` and intended revision, booted generation/kernel, systemd health and failed units; inspect boot/activation errors, filesystem/mount health, free space, network interfaces, routes and SSH. Confirm expected generation remains bootable from console.
- [ ] **DNS and ingress:** query representative local and external DNS names directly against Habiki and Fyne from an independent client; verify expected answers and failover behavior. Check Caddy configuration, private HTTPS, certificate validity and representative routes from an appropriate client.
- [ ] **Identity and state:** check Authentik server, worker and PostgreSQL health; perform a real test-account login and OIDC flow through a representative application. Verify the PostgreSQL/OpenTofu state database is reachable and state can be read using the repository wrapper without applying changes; avoid exposing state or credentials in logs. Check critical database health and representative application records.
- [ ] **Applications:** use the respective runbooks to verify Penpot project and asset access, Forgejo repository read/clone, Immich photo access, Miniflux feed access, Dependency-Track, Home Assistant, Headscale connectivity, Hermes and other inventory-listed critical applications. Confirm persistent mounts and rootful/rootless container health; distinguish a running unit from a working application. Run only non-destructive checks with authorised test accounts.
- [ ] **Observability:** validate Grafana access and health; verify Prometheus targets and recent data, Loki log ingestion, and other configured telemetry backends. Independently check Fyne's Grafana probe and confirm alert/notification delivery via an agreed safe test; do not infer delivery from an active Alertmanager alone.
- [ ] **Final decision:** review new errors and alerts against baseline, confirm backup/rollback retention and remaining risks, document outstanding failures and obtain owner sign-off. Do not report complete success if any critical check is unverified.

## Evidence and decisions still required

### Candidate preparation — 2026-12-21

- Before activation Habiki ran 26.05.16147.048a61b1bf7f. A temporary candidate based on
  `/nix/store/hb5z3q8kr5yz1j4vjyc6y4w04c8icq3n-nixos-26.11` evaluates against
  26.11.3221.1fbe61b5b277. The candidate retains `system.stateVersion` 24.11 and
  native PostgreSQL 16.16. The initial candidate was activated on 2026-12-21;
  its switch reported failure because Tempo 3 rejected the old configuration.
  The running generation is 26.11 but the booted generation is still 26.05.
  The registered channel URL is 26.11; the existing channel profile has not
  been refreshed. The candidate is not a pinned deployment contract: other inputs
  still come from Habiki's existing channels, and the normal deployment updates
  channels again. The full build was stopped after causing high load on the
  four-CPU production host, including with one Nix job and two cores. A build
  completed successfully on Bullit using the evaluated derivation, with one Nix
  job and two cores. Its output is
  `/nix/store/wki0i1lg3113rgf7mb3mf08isky6fri5-nixos-system-habiki-26.11.3221.1fbe61b5b277`.
  Bullit's indirect GC root at
  `/home/scetrov/.local/state/nixos-candidates/habiki-26.11-3221-clean` retains it;
  `habiki-26.11-3221-nixpkgs` in the same directory retains its pinned source.
  This corrected build excludes an accidental temporary template sidecar that
  changed Filebrowser's imported tool directory in the earlier candidate.
  Temporary candidate and logs are under Habiki's `/tmp/habiki-2611-eval.0TkcTS`
  and Bullit's `/tmp/habiki-bullit-build.pTjNtG`; routine cleanup may remove them.
  The corrected output was copied to and activated on Habiki. A guarded
  Ansible path now supports `nixos-rebuild switch --store-path` without refreshing
  channels. It validates the durable inventory and target, copies and verifies
  the closure and pinned nixpkgs, synchronizes the configuration, and refuses
  to switch unless a fresh evaluation produces the exact reviewed output. It
  then registers the 26.11 channel URL without updating the channel profile.
  Component-only normal rebuilds refuse to use a stale 26.05 channel. The
  automation passed the real derivation-match check and switched to the reviewed
  system, but the switch returned nonzero because Tempo failed. A subsequent
  Tempo 3 configuration switch succeeded, but Tempo was not ready because Alloy
  already owned the OTLP ports. A further switch separated those ports and a
  live Alloy-to-Tempo synthetic trace test passed. Grafana's health endpoint
  returned success, but Loki, Prometheus/Mimir and Tempo queries reported
  `Plugin not registered`. The datasource-plugin correction was deployed and
  all four Grafana datasource health checks passed. Pyroscope 2 then exposed
  an internal gRPC port collision; its correction was deployed and its
  readiness and label-query checks passed. Grafana's separate Pyroscope
  datasource plugin is missing; a signed, checksum-pinned correction is prepared.
  A comparison of 142 live `/etc/nixos` files
  against the candidate found no differences other than the intended ACME
  change; the candidate ACME template matched the current local template.
- Evaluation exposed the removed ACME `dnsPropagationCheck` option. The local
  template change removes it, uses the appropriate lego 4/5 CLI flags and
  retains the existing `ec256` certificate key type. Both the 26.05 and 26.11
  configurations evaluate and the change was deployed. The configured
  propagation wait deliberately replaces lego's DNS propagation checks.
- The 26.11 release notes flag Podman 6 networking changes. Habiki currently
  uses the netavark backend and SQLite database; its four rootful bridge
  interfaces are `podman0` through `podman3`, with no running rootless
  containers. DNS lookups between peers passed on all four current networks.
  The 26.11 candidate enables Podman's DNS firewall integration on `podman+`
  and permits TCP and UDP port 53 for that wildcard. This is configuration and
  baseline evidence only: Podman 6 DNS, publishing and firewall behavior have
  not been tested on the target system. ACME renewal and target application
  behavior are also untested.
- On 2026-12-21 the live native PostgreSQL 16 cluster's existing collation
  mismatch was repaired: 41 affected Immich indexes were rebuilt concurrently,
  then the `immich`, `postgres` and `template1` database versions and unused
  mismatched named collations were refreshed. Recorded and installed versions
  matched at 2.42. After activation with glibc 2.44, the same 41 indexes were
  rebuilt again and the database versions and unused named collations were
  refreshed to 2.44. No invalid indexes were reported. Fresh encrypted Immich
  logical dumps from before each repair are on Bullit's backup volume.
- Encrypted, best-effort service backups were taken to Bullit's
  `/mnt/backups/habiki-2026-12-20`; they decrypt and list but have not been
  restored. Hermes is incomplete, telemetry history was not captured, and the
  operator accepted the noted Hermes anonymous-volume and Forgejo mirror issues.
  This does not establish the complete inventory or restore evidence above.
- The host reported `clamdscan.service` and `forgejo-mirrors.service` failed
  before the candidate build. Neither was modified during preparation.

### Guarded prebuilt switch

The operator approved the switch on 2026-12-21. Habiki's durable
`nixos_current_version` in `src/inventory.yml` is `26.11`; the guard refuses an
extra-variable-only override. The initial switch activated 26.11 but failed
because the Tempo 2 configuration is incompatible with Tempo 3. A subsequent
Tempo 3 switch exposed a pre-existing OTLP listener collision: Alloy and Tempo
both used ports 4317/4318, and Alloy's exporter pointed back to its own receiver.
The deployed trace-pipeline correction moves Tempo to loopback ports 14317/14318
while retaining Alloy's standard loopback ingestion ports; both isolated and
live Alloy-to-Tempo trace ingestion and query tests passed. The Grafana
datasource-plugin correction was deployed and Loki, Prometheus, Mimir and
Tempo datasource health checks passed. Pyroscope 2's internal gRPC correction
was deployed; readiness and its LabelNames API passed without metastore client
errors. Grafana's separate Pyroscope datasource plugin is missing in this
nixpkgs revision. The prepared signed, checksum-pinned plugin candidate is
GC-rooted at `/home/scetrov/.local/state/nixos-candidates/habiki-26.11-3221-pyro-datasource`
on Bullit; an isolated Grafana instance using that plugin successfully queried
Habiki's Pyroscope.

With the corrected candidate still GC-rooted on Bullit, the guarded invocation is:

```bash
./scripts/play.sh --habiki-prebuilt --limit habiki --tags nixos -- \
  -e nixos_prebuilt_confirm=true \
  -e nixos_prebuilt_system=/nix/store/z9l493si58nsi8rhrzzqffs8h7kcv163-nixos-system-habiki-26.11.3221.1fbe61b5b277 \
  -e nixos_prebuilt_nixpkgs=/nix/store/hb5z3q8kr5yz1j4vjyc6y4w04c8icq3n-nixos-26.11/nixos
```

The wrapper suppresses OpenTofu-generated-secret refresh, and the prebuilt path
skips unrelated secret/user, branding, enrollment, provisioning and blanket
Podman restart tasks. The role still synchronizes `/etc/nixos`; if re-evaluation
then detects drift, it stops before registering the channel or switching, but
that synchronization has already occurred. On a successful comparison, it
registers the 26.11 channel URL without refreshing the channel profile and
activates the exact supplied closure. Until a normal full deployment refreshes
the channel, normal component-only rebuilds are blocked if their effective
nixpkgs release is stale. `--check` tests the early guard but does **not** copy
or re-evaluate the candidate and is not an activation rehearsal.

After switching, check container DNS and application health, then recheck
PostgreSQL collations and rebuild affected indexes before refreshing any changed
collation versions. Obtain separate approval for the switch and any required
maintenance. The operator approved this switch; additional disruptive repair
or rollback should follow the observed result and the operator's authorization.

- Backup recovery credentials, RPO/RTO, service owners and complete exclusions: **not fully documented**.
- Complete inventory and isolated restore: **not performed**.
- Target closure/input comparison and compatibility review: **in progress**.
- VM rehearsal, reboot and complete acceptance checks: **not performed**; the initial 26.11 activation reported a Tempo failure.
- Independent console availability: **operator confirmed**; boot-menu and recovery operation remain **untested**.
