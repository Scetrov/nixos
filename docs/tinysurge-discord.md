# TinySurge Discord on Habiki

TinySurge polls the existing Miniflux account and posts unread entries to a Discord channel. **It marks successfully posted entries read in that account**, including an existing backlog. The Habiki configuration enables it; activation occurs on the next NixOS deployment. Consider a dedicated account if this behavior is undesirable.

The `0.1.0` image is pinned by registry digest. The operator approved an exception to the repository's seven-day release waiting policy on 2026-12-09. The bot uses host networking to reach Miniflux at `127.0.0.1:8091`; its metrics and health endpoints listen only on `127.0.0.1:19102`. No external route is added. Prometheus scrapes the metrics endpoint when enabled and Alloy labels its systemd journal stream `service=tinysurge-discord`.

## Enrollment and deployment

1. Edit the encrypted Ansible Vault file `src/secrets.yml` using `ansible-vault edit src/secrets.yml`. Add these keys with real values (do not commit plaintext):

   ```yaml
   tinysurge_miniflux_api_token: 'REPLACE_WITH_MINIFLUX_PERSONAL_API_TOKEN'
   tinysurge_discord_bot_token: 'REPLACE_WITH_DISCORD_BOT_TOKEN'
   tinysurge_discord_channel_id: 'REPLACE_WITH_NUMERIC_CHANNEL_ID'
   ```

   The token belongs to the chosen existing Miniflux account. The Discord bot must be installed in the destination server and be permitted to send messages and embed links in that channel. Never paste tokens into chat or commit them unencrypted. The channel ID is not normally secret, but is kept in Vault with the credentials. Validation only permits alphanumeric, underscore and hyphen in the Miniflux token; alphanumeric, underscore, hyphen and period in the Discord token; and 15–22 decimal digits in the channel ID.
2. Confirm `tinysurge_discord_enabled: true` for Habiki in `src/inventory.yml` and `scetrov.services.tinysurge-discord.enable = true` in `src/roles/nixos/files/device-configuration/habiki.nix`. Keep these switches in sync; the first controls secret rendering, the second controls the service.
3. Review the entire working tree: a NixOS switch activates all pending host changes. Deploy with `./scripts/play.sh --limit habiki --tags nixos`. This runs the existing secrets and NixOS roles. Do not deploy until credentials and destination are confirmed.
4. Check `systemctl status podman-tinysurge-discord`, `journalctl -u podman-tinysurge-discord`, and `curl -fsS http://127.0.0.1:19102/readyz` on Habiki. Confirm the correct channel and unread queue behavior, and inspect `tinysurge_*` metrics in Prometheus/Grafana. Readiness confirms Miniflux authentication, not necessarily Discord delivery.

## Operational caveats

Posting and marking read are not atomic. If marking an entry read fails after Discord delivery, the bot remembers it only in memory and does not retry marking it in that process; it can remain unread, and a restart can post it again. A restart can also duplicate an entry if it occurs between posting and marking it read. Check logs and reconcile unread entries deliberately after failures. Feed metadata and article URLs are sent to Discord and may be logged. The article scraper's private-network protection remains enabled.

Disable both switches and redeploy to stop the bot. Rotate exposed credentials in their issuing services, update Vault, and rerun the targeted deployment. The container runtime receives tokens through its environment; root and container administrators can inspect them. No live deployment or delivery verification is implied by this document.
