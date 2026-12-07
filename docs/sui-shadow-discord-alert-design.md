# Habiki Sui shadow alerts: Discord notification design

**Deployed and verified on Habiki on 2026-12-07.** The route remains Grafana Alerting → Habiki's local Grafana OnCall → Scetrov's existing Discord webhook. The separately approved synthetic drill fired at 21:20:55 and resolved from the source at 21:21:54 Europe/London. Both cards showed OnCall group `IPVZXXKHRGMEZ` and the Grafana rule link. Discord accepted both, Scetrov confirmed receipt, and the synthetic fixture was removed. The template change replaces the two plain-text messages with matched, compact Discord embeds. Grafana owns evaluation, OnCall owns grouping and incident state, and Discord delivers the notice. No bot, relay, Cloud IRM, or new receiver is needed.

## What the current route can support

Habiki’s confirmed drill used the real `SuiShadowValidationFailed` rule. The existing Grafana webhook carries the group key, `drill` marker, common annotations, and individual alerts; the two observed OnCall outgoing events both contain the public `alert_group.id` and `event.time`. This was verified from field names and non-secret flags on the completed firing and resolution records, without replaying the notification. The [Grafana webhook contract][grafana-webhook] documents these Grafana fields, and [the pinned OnCall source][oncall-events] shows how it builds the outgoing events.

Two Habiki-specific details matter:

- The outgoing `resolve` event from the drill **still carried `alert_payload.status=firing`**. Use OnCall’s `event.type` and the configured webhook trigger to render the notification state, not that embedded payload. The stored OnCall record proves the drill resolved from the source, but the outgoing record did not identify the resolver. Say **“Closed in OnCall”**, not **“Build passed”** or **“Service healthy.”** Only distinguish source recovery from manual close if fixtures prove the outgoing data supports that distinction.
- The cards deliberately link to the trusted public Grafana rule and show the OnCall group ID as text. OnCall’s generated `permalinks.web` points at Habiki’s private Grafana API callback. The [public OnCall UI path][oncall-link] also failed Scetrov’s signed-in check: the pinned plugin calls `/api/access-control/users/:id/permissions`, which [Grafana 13.0.13 no longer registers][grafana-ac-api]. The managed plugin credential successfully read the user and team rosters, but the permissions call returned 404. The native OnCall engine and Discord delivery are independent of this browser check. Restore the direct group link only after repairing the UI and confirming the exact group under normal SSO.

## The cards

The first screen should say **what happened, where, what it affects, and what to do next**. This is an internal testnet validation failure, not evidence of a Sui mainnet outage. Following [Grafana guidance][grafana-practice] and [Google SRE’s human-facing alerting guidance][sre], make the next action clear and avoid paging for missing shadow data outside an armed trial. Use one embed per state transition and one short text fallback so a push preview makes sense without the embed.

**Example firing card** — the stage and candidate below are illustrative, not observations from the drill:

> **FIRING · Sui testnet shadow validation**
>
> **Habiki · Testnet** · Candidate validation blocked. No production impact is implied.
>
> **Stage** Fixture validation · **Candidate** `testnet-vX.Y.Z`
>
> **Next:** Open the Grafana rule and inspect the shadow trial journal before retrying.
>
> **View Grafana rule** · Group `I7ICYE3AHT1RK` · 20:03 UTC

**Example resolution card**:

> **RESOLVED · Sui testnet shadow validation**
>
> **Habiki · Testnet** · The alert group is closed in OnCall.
>
> **View Grafana rule** · Group `I7ICYE3AHT1RK` · 20:04 UTC

Use red and green as secondary cues, with `FIRING` and `RESOLVED` always in text. Prefix **`DRILL`** in both the fallback text and the embed title when the explicit group label says `drill=true`. Avoid a stage or candidate field when the value is absent or ambiguous. Use `event.time` as the Discord embed’s ISO 8601 `timestamp`; omit it if invalid. Prefer two linked messages over editing the first in place: both transitions are visible, and no persistent Discord message-to-OnCall state is needed. Discord documents [embed fields and limits][discord-message]; use much smaller local limits (80-character titles, 300-character summaries, up to four fields, links controlled by configuration).

## Alert identity and optional details

Keep the existing grouping by `alertname`, `grafana_folder`, and `drill`, and continue to hand Grafana’s `groupKey` through to OnCall. This preserves the observed firing/resolved pairing and keeps synthetic and real alerts separate. Leave group timing and repeat intervals alone for this presentation change; [Grafana’s grouping guide][grafana-grouping] explains how those knobs affect notification latency and volume.

Do not add candidate, commit, outcome, or failed stage to the alert’s identifying labels. The current PromQL aggregates them away intentionally; attaching them to the condition could split one failure into new instances or make recovery look like unrelated churn. Put descriptive details in **annotations**, following [Grafana’s rule annotation reference][grafana-template]. Ship the richer card with the existing summary and stable context first. Add an optional candidate/stage annotation only after a separate query can deterministically match it to the same trial, including when stable and prerelease samples overlap. Until then the Grafana rule or a verified shadow-specific dashboard is the source for diagnostics, not the production discovery panel. [Grafana’s rule-to-panel links][grafana-link] can supply a useful secondary link once the correct panel is available.

## Delivery and safety

- Keep `allowed_mentions: {"parse": []}` and do not copy arbitrary Markdown, usernames, build output, tokens, private addresses, or entire alert payloads into Discord. Use the pinned Jinja renderer’s `tojson` for interpolated values and keep the event and link sources fixed. No action buttons, Discord acknowledgements, or automatic role pings. Acknowledge or silence in the authenticated OnCall UI. See [Discord webhook documentation][discord-webhook] and [the pinned OnCall renderer][oncall-renderer].
- Consider `wait=true` on the existing webhook execution URL (add the query flag at provisioning, not to the Vault credential). Discord documents that this waits for server confirmation and returns the created message on successful execution. It is stronger evidence than an empty `204`, but neither is proof a human saw the message. If enabled, retain only status, time, group and message identifiers in operational evidence, not the response body. The existing OnCall execution history retains request/response data, so manage who can see it and never export it raw.
- Check outgoing delivery status and worker health separately from whether Grafana fired. Discord expects clients to honor [`Retry-After` on 429][discord-rate]; the pinned OnCall execution path records HTTP responses but does not turn non-2xx responses into retryable exceptions. Verify the failure path without live Discord spam. Do not assume guaranteed retries, and do not notify about broken Discord delivery only through that same Discord route. If assured delivery or threaded updates later become a requirement, reassess an independent fallback or a maintained relay; neither is needed for this low-volume presentation change.
- Keep inbound OnCall on loopback, Discord credentials in Vault, and rendering in the existing repo-managed webhooks. [Grafana Labs archived OnCall OSS][oncall-archive]; treat the pinned behavior and known limitations as explicit, not as guarantees from Cloud IRM documentation.

## Acceptance before publication

1. Render offline against sanitized firing and resolve fixtures from the proven schema plus missing optional fields, a manual close, stale embedded `status`, malicious Markdown/mentions, and a long message. Assert valid JSON, bounded lengths, no mentions, no secret/private URLs, no false “healthy” wording, and the same public URL and group ID in both cards. Render a `drill=true` fixture and a real unlabeled fixture; only the former says `DRILL`. From the repository, `SUI_ONCALL_RENDER_CHECK=1 python3 -m unittest scripts.tests.test_reconcile_sui_shadow_oncall` exercises the pinned renderer on Habiki with sanitized fixtures and makes no Discord request.
2. Preview the renders without sending anything. Verify that the public Grafana rule URL targets the existing rule. Do not include a direct OnCall link until the signed-in UI compatibility check passes.
3. Apply only the reviewed notification-template changes through the repository and verify the exact installed templates. If separately approved for **one** firing/resolution pair, drive the same actual rule using the existing isolated drill. Verify one card per transition, the same OnCall group resolves from the source, no extra mention or page, Discord acceptance, readability on desktop/mobile, and Scetrov’s receipt. Remove the synthetic fixture; retain only redacted evidence. The rollback is the previous two message templates; leave rule routing and the working contact point unchanged.

[grafana-practice]: https://grafana.com/docs/grafana/latest/alerting/guides/best-practices/
[grafana-webhook]: https://grafana.com/docs/grafana/latest/alerting/configure-notifications/manage-contact-points/integrations/webhook-notifier/
[grafana-template]: https://grafana.com/docs/grafana/latest/alerting/alerting-rules/templates/reference/
[grafana-grouping]: https://grafana.com/docs/grafana/latest/alerting/fundamentals/notifications/group-alert-notifications/
[grafana-link]: https://grafana.com/docs/grafana/latest/alerting/alerting-rules/link-alert-rules-to-panels/
[grafana-ac-api]: https://github.com/grafana/grafana/blob/v13.0.13/pkg/services/accesscontrol/api/api.go
[discord-webhook]: https://docs.discord.com/developers/resources/webhook#execute-webhook
[discord-message]: https://docs.discord.com/developers/resources/message#embed-object
[discord-rate]: https://docs.discord.com/developers/topics/rate-limits
[oncall-link]: https://github.com/grafana/oncall/blob/v1.16.11/engine/apps/grafana_plugin/ui_url_builder.py#L10-L34
[oncall-events]: https://github.com/grafana/oncall/blob/v1.16.11/engine/apps/webhooks/tasks/trigger_webhook.py#L92-L224
[oncall-renderer]: https://github.com/grafana/oncall/blob/v1.16.11/engine/apps/webhooks/models/webhook.py#L207-L256
[oncall-archive]: https://grafana.com/blog/grafana-oncall-maintenance-mode/
[sre]: https://sre.google/sre-book/monitoring-distributed-systems/
