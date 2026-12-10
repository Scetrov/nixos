# Headscale control plane

## Ownership and network boundary

`src/roles/nixos/files/etc/nixos/modules/headscale.nix` runs the native
Headscale service on Habiki with SQLite WAL state in
`/var/lib/headscale/db.sqlite`. Preserve the service-owned database and controller
keys across restart, rebuild and disablement; a new empty database is not a
recovery of existing node registrations.

The advertised controller URL is `https://headscale.net.scetrov.live:8443`.
Caddy terminates the existing Cloudflare DNS-01 certificate and proxies to
`127.0.0.1:8090`. The router-facing 8443 listener must expose only this hostname's
controller protocol, not other Habiki sites. Do not add Authentik forward-auth:
Headscale owns node admission, and protocol clients cannot complete browser SSO.
Debug/metrics stay on `127.0.0.1:9091` and are not proxied publicly.

Cloudflare DDNS updates the IPv4 record every five minutes, unproxied; IPv6
publication is disabled. Its zone-scoped DNS-edit credential is supplied as an
agenix environment file for `cloudflare-ddns`, never copied into documentation
or Nix-store content. A usable public DNS answer, router TCP forwarding and
valid HTTPS are separate checks; local reachability alone proves none of them.
Embedded DERP was deferred; it is not part of the controller acceptance contract.

## Admission and private services

`/etc/headscale/policy.hujson` is declaratively generated with an explicit
allow-all ACL: **every joined node, including tagged nodes, existing local users,
and nodes enrolled using preauth keys, can initiate traffic to every other
node on all ports**. Host firewalls and service authentication remain separate
controls. New enrolments are not the only admission path; inventory existing
users, nodes and keys before activating this policy, and revoke unneeded keys.
Keep policy changes in Nix, not the dashboard.

Authentik's Headscale OIDC application permits the reviewed owner only. Install
the Tailscale client and use `tailscale up --login-server
https://headscale.net.scetrov.live:8443` on Linux; complete the resulting
browser login. Other clients need the equivalent custom coordination server.
The existing Authentik hostname is not publicly resolvable; an unenrolled
client must currently have LAN access (or another authorized path to Authentik)
for the browser flow. Do not assume off-LAN first enrolment works or expose the
identity service without an explicitly reviewed ingress design.
The Headscale and Headplane applications have separate OIDC credentials and
restrict both group membership and the immutable owner UUID. Group changes alone
do not authorize another identity: the policy must also be reviewed and changed.
Never put proxy forward-auth in front of the Headscale protocol.

Headscale 0.29's `node.expiry` applies to all non-tagged nodes, including
unattended registrations, not just OIDC devices. It is intentionally not set to
90 days until unattended node lifecycle and migration are resolved. Portable
nodes therefore do not have the proposed 90-day expiry guarantee. Remove or
expire lost nodes promptly; disabling Authentik access or expiring an enrollment
key is not proof that an already enrolled node is revoked.

The NixOS role's `headscale-enrolment.yml` enrolls Habiki only when it lacks a
running tailnet identity, using a one-hour preauth key under `no_log`. The
installed `headscale-enrolment` helper supports creating a user, creating a
reusable key for a numeric user ID (1h, 24h or 7d), and expiring a key. Use these
only through authorized operator/Ansible workflows; key creation prints a
credential, so capture it privately and never paste it into chat or logs.
Expiring an enrollment key is not proof of revocation of an already enrolled node;
review node/session policy separately.

MagicDNS uses `tailnet.net.scetrov.live`, leaves local DNS override disabled,
and maps the dashboard name and `s3.tailnet.net.scetrov.live` to `100.64.0.1`.
Managed LAN clients also resolve the dashboard name to Habiki's LAN address;
clients that do not use MagicDNS or managed hosts entries need an appropriate
resolver. Preserve that existing
Garage client path; see [Garage](garage-backup-target.md). Tailnet transport
and application authorization remain separate boundaries.

## Headplane administration

Headplane listens on `127.0.0.1:7891`; Caddy serves
`https://tailnet.net.scetrov.live/admin/` to LAN, loopback and tailnet clients
only. Its own Authentik OIDC application is restricted to the owner. API-key
login is disabled; the first successful OIDC login bootstraps Headplane's owner,
so verify the identity binding before first login. Its 24-hour cookie is separate
from Authentik's own SSO session. Headplane is an observation interface, not a
source of truth for policy, DNS, managed hosts or routes. It remains an
administrative API client; read-only Headscale configuration files do not make
all dashboard operations read-only.

Headscale creates an OIDC-backed user on that identity's first successful device
registration; `headscale users create` instead creates a separate local user.
For first-time setup, enrol a portable device before signing into Headplane. If
Headplane already shows its account picker and the correct user is absent, do
not select another person's or a service account. Complete a device enrolment,
then sign out of Headplane and sign in again. Headplane 0.7 attempts automatic
linking during the OIDC callback, first by subject and then by email; verify the
result rather than assuming a matching display name proves ownership. Removing
a device does not remove its Headscale user. A one-time disposable client can
bootstrap the real OIDC user when no portable device is available; remove only
the verified temporary node afterwards.

The root-owned `headplane-key` unit creates an API key with a 90-day lifetime,
stores it mode 0400 outside the Nix store, and rotates it after 60 days. A daily
timer checks rotation; an active dashboard is restarted to load the replacement.
The prior key can remain valid until expiry. The dashboard receives its copy
through systemd credentials, runs as the separate `headplane` user and uses
protected agenix OIDC and cookie secrets. Revoke compromised keys explicitly;
rotation is not instant revocation. Back up Headplane state and controller state
separately. `HeadplaneServiceUnavailable` probes the loopback TCP listener; it
does not prove OIDC authentication succeeds. Inspect key-rotation unit failures
separately.

The NixOS channel currently packages Headplane 0.7.0, older than upstream 0.8.2.
We use the native Nix package rather than the upstream container: its Node runtime
is 24.22.3 and the optional agent is disabled. Upstream's high-severity
[GHSA-jhh3-g853-mxjc](https://github.com/tale/headplane/security/advisories/GHSA-jhh3-g853-mxjc)
concerns the older container image's CA bundle; reassess this exception on upgrades.
OIDC-only login is enforced. Review upstream advisories and the packaged runtime
before changing the version or enabling other authentication modes.

## Deployment and checks

Review the OpenTofu plan through `scripts/tofu.sh`, then apply and refresh the
generated secrets through the wrapper before rendering Habiki's agenix secrets.
The shared state includes the local OnCall provider; an authenticated Habiki SSH
forward to its loopback API may be needed for a full plan. Do not apply unrelated
Grafana drift as part of the Tailnet change.
The generated-secret renderer requires the new outputs; do not refresh it against
a state that lacks the corresponding resources. The scoped Habiki workflow
renders only Tailnet credentials, stages the owning modules and prebuilds without
refreshing channels or stopping Frontier Indexer. Review the built generation and
its closure before explicitly activating it:

```sh
ansible-playbook -i src/inventory.yml src/tailnet-deploy.yml --limit habiki \
  --vault-password-file "$HOME/.ansible/nixos_vault_password"
# After reviewing the build:
ansible-playbook -i src/inventory.yml src/tailnet-deploy.yml --limit habiki \
  --vault-password-file "$HOME/.ansible/nixos_vault_password" -e tailnet_activate=true
./scripts/play.sh --limit fyne,habiki --tags local-dns
nix-instantiate --eval --strict --json --expr 'import ./src/roles/nixos/tests/headscale-eval.nix {}'
```

The local-dns workflow restarts Blocky on both resolvers; allow time for list
loading and verify both answer before considering DNS available.

After an authorized rollout, verify `headscale`, `tailscaled` and
`cloudflare-ddns` units, persistent state permissions, loopback listeners,
the DDNS answer and external HTTPS on 8443. Verify approved and denied OIDC
enrolment, the dashboard OIDC login, local/tailnet DNS resolution, and the
explicit all-nodes ACL, including existing nodes. Check that
other Caddy sites/debug endpoints cannot be reached through the forwarded port.
A restart/rebuild must preserve known nodes. Existing journals and private
Prometheus/Grafana health signals should expose controller/DDNS failures;
external reachability must be checked independently of loopback metrics.

For recovery, retain controller state/keys and restore them only through reviewed
automation with the service stopped. Reapply DNS/Caddy/policy and verify existing
nodes reconnect before issuing replacement enrollment credentials. Disablement
must remove dedicated ingress/DDNS/monitoring deliberately without deleting
node state or widening other service access. No off-host restore test is claimed
by this documentation consolidation.
