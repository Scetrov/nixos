# Sui maintenance on Habiki

Habiki's configuration enables `scetrov.services.sui-maintenance` with a
pinned `Scetrov/sui-move-builder` revision and Nix source hash. Change the pin
in Habiki's device configuration and deploy through the repository's targeted
NixOS/Ansible workflow (`--limit habiki --tags nixos`) after rollout approval.
Do not copy or enable the builder's generic user units on Habiki.

This initial unit is discovery-only. It refuses a candidate recipe file, does
not require Podman or release credentials, and uses immutable source and a
private systemd state directory. It writes the ledger, backup and metrics file
there. Access the private state via authorized host operations, not by opening
its permissions. Candidate builds and publishing require separate rollout
configuration.

Habiki enables the opt-in `enableMonitoring` profile. This profile uses
an unprivileged system user and atomically exports only `sui-canary.prom` to an
Alloy-readable directory. Local Prometheus scrapes Alloy's loopback endpoint
and evaluates the pinned builder revision's rules; it forwards metrics to the
existing remote-write destination. Before enabling it on a host that has
already run discovery, back up the ledger and verify that systemd preserves
and re-owns the existing private state when switching from the dynamic user.
Deploy without refreshing channels, and prebuild before stopping services:

```sh
./scripts/play.sh --limit habiki --tags nixos -- \
  --extra-vars '{"nixos_refresh_channels":false,"nixos_prebuild_before_switch":true}'
```

Afterwards verify the scrape, alert evaluation, and a dashboard query. The
[service dashboard](https://metrics.net.scetrov.live/grafana/d/sui-network-maintenance/sui-network-maintenance)
is managed through OpenTofu and reads discovery metrics from Mimir. External
notification routing is not configured by this module.

After deployment, use `systemctl list-timers sui-maintenance.timer` to inspect
scheduling, `systemctl start sui-maintenance.service` for an on-demand run, and
`journalctl -u sui-maintenance.service` for evidence. In Loki, filter on
`{service="sui-maintenance", unit="sui-maintenance.service"}`. To pause persistently,
disable the option in Habiki's configuration and redeploy. To pause immediately,
stop the timer on Habiki; stop the service separately if an active tick must be
interrupted.

## Handoff credential checks

Vault is the source of truth. Keep `sui_maintenance_gpg_recovery_key` in
Vault; only `sui_maintenance_gpg_signing_key` (the signing-subkey export) and
`sui_maintenance_github_app_private_key` are rendered through agenix. The Age
recipients are the existing recovery operators and Habiki, not other hosts.
The local PEM check does not use an App ID or installation ID or verify remote
permissions. Before any future publishing rollout, provision both IDs in Vault
and confirm the App installation selects only the fork and grants Contents
read/write.

These checks are opt-in. To stage credentials on an approved rollout, target
only Habiki, enable `sui_maintenance_credentials_enabled` in the Ansible run,
and set `scetrov.services.sui-maintenance.enableHandoffCredentials` and the
public `signingFingerprint` (40 or 64 uppercase hexadecimal characters) in
the device configuration. That setting is the sole fingerprint used for
validation: the signer check must produce a signature with that exact subkey.
The controller requires a private tmpfs runtime directory to render these credentials.

The discovery service receives neither credential. To validate the deployed
credentials without contacting GitHub or creating a tag, start
`sui-maintenance-signer-check.service` and
`sui-maintenance-pusher-check.service` separately using authorized host
operations. The signer imports only a subkey into a temporary keyring and
signs a fixed local check; the pusher check validates the PEM without requesting
a token. Neither unit runs on a timer, and neither enables handoff or publishing.

For evaluation without fetching the reviewed source or activating a host, run
`nix-instantiate --eval --strict tests/sui-maintenance-eval.nix` from this repo.
