#!/usr/bin/env python3
"""Reconcile two local OSS webhooks without sending the unsupported preset field."""

import json
import os
import re
import sys
from textwrap import dedent
from urllib.error import HTTPError, URLError
from urllib.request import HTTPRedirectHandler, Request, build_opener


GRAFANA_UI = "https://metrics.net.scetrov.live/grafana"
RULE_URL = f"{GRAFANA_UI}/alerting/grafana/habiki-sui-shadow-validation-failed/view"


def discord_card_template(state):
    # State comes from the configured OnCall transition, never alert_payload.status.
    description, colour, next_action = {
        "firing": (
            "Habiki · Testnet — candidate validation blocked or transient. "
            "This alert does not indicate a production outage.",
            0xFF3E8D,
            "Open the Grafana rule and inspect the shadow trial journal before retrying.",
        ),
        "resolved": (
            "Habiki · Testnet — the alert group was closed in OnCall.",
            0x008791,
            "",
        ),
    }[state]
    copy = {
        "status": state.upper(), "description": description, "colour": colour,
        "next_action": next_action, "rule_url": RULE_URL,
    }
    return "{% set card = " + json.dumps(copy, ensure_ascii=False) + " %}\n" + dedent(r"""
        {%- set labels = alert_payload.get('groupLabels', {}) if alert_payload is mapping else {} -%}
        {%- set prefix = 'DRILL · ' if labels is mapping and labels.get('drill') == 'true' else '' -%}
        {%- set candidate_id = alert_group.get('id', '') if alert_group is mapping else '' -%}
        {%- set valid_id = candidate_id is string and candidate_id | regex_match('^[A-Z0-9]{6,40}$')
            and candidate_id == candidate_id | trim -%}
        {%- set rule_link = '[View Grafana rule](' ~ card.rule_url ~ ')' -%}
        {%- set raw_time = event.get('time', '') if event is mapping else '' -%}
        {%- set parsed = raw_time | iso8601_to_time if raw_time is string and raw_time | length <= 40 else none -%}
        {%- set timestamp = parsed | datetimeformat_as_timezone('%Y-%m-%dT%H:%M:%SZ')
            if parsed and parsed.tzinfo is not none else none -%}
        {%- set fields = [{'name': 'Next', 'value': card.next_action}] if card.next_action else [] -%}
        {%- set embed = {
            'title': prefix ~ card.status ~ ' · Sui testnet shadow validation',
            'description': card.description,
            'color': card.colour,
            'url': card.rule_url,
            'fields': fields + [{'name': 'Link', 'value': rule_link}]
        } -%}
        {%- if valid_id -%}
            {%- set embed = dict(embed, footer={'text': 'OnCall group ' ~ candidate_id}) -%}
        {%- endif -%}
        {%- if timestamp -%}
            {%- set embed = dict(embed, timestamp=timestamp) -%}
        {%- endif -%}
        {{ {'content': prefix ~ card.status ~ ' · Habiki · Sui testnet shadow',
            'allowed_mentions': {'parse': []}, 'embeds': [embed]} | tojson }}
    """).strip()


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *_args, **_kwargs):
        return None


def main():
    token = os.environ["TF_VAR_grafana_token"]
    discord = os.environ["TF_VAR_sui_shadow_discord_webhook"]
    integration = os.environ["SUI_ONCALL_INTEGRATION"]
    opener = build_opener(NoRedirect)

    def request(method, target="", payload=None):
        url = "http://127.0.0.1:11808/api/v1/webhooks/" + target
        body = None if payload is None else json.dumps(payload).encode()
        try:
            with opener.open(Request(url, body, {
                "Authorization": token, "Content-Type": "application/json",
            }, method=method), timeout=15) as reply:
                return json.load(reply)
        except HTTPError as error:
            raise SystemExit(f"OnCall webhook {method} failed: HTTP {error.code}") from None
        except (URLError, TimeoutError, ValueError):
            raise SystemExit(f"OnCall webhook {method} did not return valid JSON") from None

    rows = []
    for page in range(1, 26):
        result = request("GET", f"?page={page}")
        rows.extend(result["results"])
        if not result.get("next"):
            break
    else:
        raise SystemExit("OnCall webhook listing exceeded bounded pagination")

    for state, trigger in (("firing", "escalation"), ("resolved", "resolve")):
        name = f"Sui shadow {state} to Scetrov Discord"
        matches = [row for row in rows if row["name"] == name]
        if len(matches) > 1 or (matches and matches[0]["integration_filter"] != [integration]):
            raise SystemExit(f"Refusing to modify an unrelated or ambiguous webhook: {name}")
        payload = {
            "name": name,
            "url": discord,
            "integration_filter": [integration],
            "trigger_type": trigger,
            "is_webhook_enabled": True,
            "forward_all": False,
            "http_method": "POST",
            "data": discord_card_template(state),
        }
        if matches:
            key = matches[0]["id"]
            if not re.fullmatch(r"[A-Za-z0-9_-]+", key):
                raise SystemExit("Invalid webhook identifier")
            request("PUT", f"{key}/", payload)
        else:
            request("POST", payload=payload)
    print("Reconciled the two scoped OnCall webhooks")


if __name__ == "__main__":
    try:
        main()
    except (KeyError, TypeError, AttributeError):
        sys.exit("Unexpected OnCall webhook response or missing provisioning input")
