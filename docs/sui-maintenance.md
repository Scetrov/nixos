# Sui maintenance on Habiki

Habiki's configuration enables `scetrov.services.sui-maintenance` with a
pinned `Scetrov/sui-move-builder` revision and Nix source hash. Change the pin
in Habiki's device configuration and deploy through the repository's targeted
NixOS/Ansible workflow (`--limit habiki --tags nixos`) after rollout approval.
Do not copy or enable the builder's generic user units on Habiki.

Change Habiki only through this checkout and its targeted deployment. The discovery unit refuses candidate recipes, does not require Podman or release credentials, and writes its ledger, backup, and metrics in a private systemd state directory. A shadow trial uses a separate state directory; never copy its recipe into the discovery state directory.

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

After deployment, use `systemctl list-timers sui-maintenance.timer` and `journalctl -u sui-maintenance.service` for read-only inspection. In Loki, filter on `{service="sui-maintenance", unit="sui-maintenance.service"}`. Pause or restore the timer or service through Habiki's NixOS configuration and targeted deployment.

## Reviewed upstream withdrawals

`scetrov.services.sui-maintenance.withdrawalPolicyFile` defaults to `null`. After
independent review, set it to an immutable Nix store copy of the public policy
JSON (for example, `builtins.path { path = ./sui-withdrawals.json; }`). Review the
policy alongside the pinned builder revision and hash: the runner at that
revision must support `SUI_MAINTENANCE_WITHDRAWALS_FILE`. Only the discovery
unit receives the policy; it does not enable a shadow build or grant access to
signing or registry credentials.

Before rollout, back up the ledger and confirm the approval's `tag`, `commit`,
and any recorded `tagObject` and `releaseId` match its retained observation
exactly. Use schema version `1` with a `withdrawals` array, and reference the
independent review in the entry's `reason`. Verify public upstream absence; a
missing or inconclusive lookup alone is not authorization. Do not deploy with
a dummy ID, replace the ledger, or reuse a tag that changed or reappeared.

After the targeted rollout and next timer tick, verify that the original
`observedTags` entry remains intact, the matching `withdrawnTags` entry was
added, discovery resumes for the affected lane, and the other lanes continue
independently. This does not qualify the newly selected release, move an alias,
or publish or delete anything. If discovery stays blocked, inspect the journal
and preserve the ledger rather than weakening the approval checks.

## Overnight testnet shadow trial

`shadowTrial` is disabled by default. Verify an available build volume or quota and reserve a non-overlapping 65,536-ID subordinate UID/GID range. Stage the independently approved `candidate.bundle` and one-lane `reviewed-recipes.json` via the Habiki-only `sui_shadow_inputs_dir` Ansible variable. Include `trial.json` with `enable`, `arm`, `commit`, `bundleSha256`, `recipeSha256`, `image`, `date`, and `subIdStart`. The role backs up the discovery configuration and ledger before staging.

First deploy `enable: true, arm: false`, with prebuild enabled. This starts the pinned image once under the dedicated rootless user without network or recipe execution inside the container. The smoke check must verify the inherited 6 GiB cgroup and log `Shadow smoke passed`. Only then redeploy with `arm: true`. Habiki's device configuration consumes the staged JSON; an ordinary deployment without `sui_shadow_inputs_dir` removes trial enablement. Prebuild the targeted NixOS generation and validate rootless Podman on Habiki before relying on unattended execution.

The existing timer starts the separate shadow service after successful discovery, within 00:00–05:00 Europe/London on the selected date. It does not start a new attempt in the final hour of the window. The shadow service uses a dedicated user and isolated ledger, enforces `MemoryMax=6G` with swap available, and mounts no release credentials. Mainnet and devnet are never eligible for builds in the shadow service. Check the shadow journal for the enforced limit, resource use and attempt result, and verify that the next unchanged tick advances discovery without creating a second build log. Redeploy without `sui_shadow_inputs_dir` after the exercise; keep the shadow ledger and evidence.

Grafana reads shadow metrics with the separate `sui_shadow_canary_` prefix from Mimir. The required route is Grafana Alerting → Habiki's local Grafana OnCall → Scetrov's Discord destination. The Grafana `Scetrov` Discord contact-point test bypasses OnCall and is not evidence for this route. Keep the incoming OnCall webhook on loopback and keep webhook credentials in Vault. Do not add a Prometheus Alertmanager or use Grafana Cloud IRM.

Standard `scripts/tofu.sh` plans and applies also refresh OnCall resources. They require non-interactive SSH access to `habiki` and a free local `127.0.0.1:11808`. The wrapper forwards that port to Habiki's `127.0.0.1:18080` only for the OpenTofu command and closes it before refreshing generated secrets. If binding fails, check for another active run; do not expose the engine publicly or reuse an unknown listener. Pass plan and apply options explicitly rather than through `TF_CLI_ARGS`.

After the NixOS deployment, run `ansible-playbook -i src/inventory.yml src/oncall-bootstrap.yml --limit habiki --vault-password-file ~/.ansible/nixos_vault_password` to connect the plugin to its loopback engine. It refuses to replace a connection to a different engine. Set `grafana_oncall_scetrov_discord_webhook` in encrypted `src/secrets.yml` before planning the route. Use `./scripts/tofu.sh --habiki-oncall -- plan -out=/absolute/private/path` to plan only the shadow route. Review the plan, then run `./scripts/tofu.sh --habiki-oncall -- apply /absolute/private/path`. The wrapper opens a temporary SSH tunnel to the local OnCall API and refuses unrelated or destructive changes. Store saved plans privately and remove them after use: the incoming and outgoing webhook URLs are credentials.

`SuiShadowValidationFailed` watches testnet `blocked` and `transient` validation outcomes; absent shadow data does not page. With the approved trial armed and one firing/resolution pair authorized, run `ansible-playbook -i src/inventory.yml src/oncall-shadow-drill.yml --limit habiki -e sui_shadow_drill_confirm=true`. It supplies `blocked` then `green` samples with a distinct `drill="true"` identity through the existing shadow scrape, not the production discovery series. The fixture expires after ten minutes and the playbook removes it. The playbook checks that Discord accepted both sends and the source resolved the same OnCall group; confirm receipt with Scetrov separately. Until those checks pass, treat the route as unverified.

OSS 1.16.11 needs the existing private Podman-to-host Grafana callback because it drops subpaths from API URLs. Keep browser traffic on the normal Grafana URL and use the native OnCall API via the scoped wrapper for service-account checks. OnCall engine access logs can contain the incoming token as a separate field as well as in the request path; do not share raw lines.

For incoming credential recovery, run `src/oncall-rotate-shadow-ingress.yml` using the same inventory and limit, with `-e sui_shadow_ingress_rotation_confirm=true`, then apply a fresh scoped OpenTofu plan immediately. Rotation refuses active groups, preserves their history, and does not send another alert.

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
