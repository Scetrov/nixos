import io
import json
import os
import shlex
import subprocess
import unittest
from unittest.mock import patch

from scripts import reconcile_sui_shadow_oncall as reconcile


class ShadowWebhookReconciliationTests(unittest.TestCase):
    def run_reconcile(self, existing):
        inputs = {
            "TF_VAR_grafana_token": "fixture-only",
            "TF_VAR_sui_shadow_discord_webhook": "https://discord.invalid/test",
            "SUI_ONCALL_INTEGRATION": "INTEGRATION",
        }
        replies = [io.BytesIO(json.dumps(payload).encode()) for payload in (
            {"next": None, "results": existing}, {}, {},
        )]
        with patch.dict(os.environ, inputs), patch.object(reconcile, "build_opener") as factory:
            client = factory.return_value
            client.open.side_effect = replies
            reconcile.main()
            return [call.args[0] for call in client.open.call_args_list]

    def test_creates_firing_and_resolve_without_the_unsupported_preset(self):
        listing, firing, recovery = self.run_reconcile([])
        self.assertEqual(listing.method, "GET")
        self.assertEqual((firing.method, recovery.method), ("POST", "POST"))
        for request, state, trigger in [(firing, "firing", "escalation"), (recovery, "resolved", "resolve")]:
            payload = json.loads(request.data)
            self.assertNotIn("preset", payload)
            self.assertEqual(payload["trigger_type"], trigger)
            self.assertEqual(payload["integration_filter"], ["INTEGRATION"])
            self.assertEqual(payload["data"], reconcile.discord_card_template(state))

    def test_reuses_a_scoped_webhook(self):
        _, firing, _ = self.run_reconcile([{
            "name": "Sui shadow firing to Scetrov Discord",
            "id": "EXISTING",
            "integration_filter": ["INTEGRATION"],
        }])
        self.assertEqual(firing.method, "PUT")
        self.assertTrue(firing.full_url.endswith("/EXISTING/"))

    def test_refuses_to_take_over_a_webhook_for_another_integration(self):
        with self.assertRaisesRegex(SystemExit, "unrelated or ambiguous"):
            self.run_reconcile([{
                "name": "Sui shadow firing to Scetrov Discord",
                "id": "EXISTING",
                "integration_filter": ["UNRELATED"],
            }])


@unittest.skipUnless(os.environ.get("SUI_ONCALL_RENDER_CHECK") == "1", "opt-in read-only Habiki renderer")
class PinnedOnCallRendererTests(unittest.TestCase):
    def test_cards_render_in_the_actual_oss_sandbox_without_sending(self):
        group = "I7FIXTURE1234"
        dirty = '@everyone <@&123> [steal](https://untrusted.invalid/) "quote"\n' * 200
        fired = {
            "alert_group": {"id": group, "permalinks": {"web": "http://10.88.0.1:3005/private"}},
            "alert_payload": {"status": "firing", "groupLabels": {}, "commonAnnotations": {"summary": dirty}},
            "event": {"type": "escalation", "time": "2026-12-07T20:03:55.662155+00:00"},
        }
        drill = {**fired, "alert_payload": {**fired["alert_payload"], "groupLabels": {"drill": "true"}}}
        # Both source recovery and manual closure can carry stale firing payloads.
        closed = {**drill, "event": {"type": "resolve", "time": "2026-12-07T21:04:54+01:00"}}
        invalid = {
            "alert_group": {"id": "I7FIXTURE1234\n"}, "alert_payload": {"groupLabels": dirty},
            "event": {"time": "2026-02-31T20:03:55Z"},
        }
        fixtures = [("firing", fired), ("firing", drill), ("resolved", closed), ("resolved", {}), ("firing", invalid)]
        program = (
            "import json, sys; from apps.webhooks.utils import apply_jinja_template_for_json; "
            "cases = json.load(sys.stdin); "
            "print(json.dumps([json.loads(apply_jinja_template_for_json(t, context)) for t, context in cases]))"
        )
        result = subprocess.run(
            ["ssh", "-o", "BatchMode=yes", "habiki", "sudo -n podman exec -i oncall-engine "
             "python manage.py shell -c " + shlex.quote(program)],
            input=json.dumps([(reconcile.discord_card_template(state), context) for state, context in fixtures]),
            capture_output=True, text=True, timeout=45, check=True,
        )
        cards = json.loads(result.stdout)
        self.assertEqual(len(cards), len(fixtures))
        for card in cards:
            self.assertEqual(card["allowed_mentions"], {"parse": []})
            self.assertEqual(len(card["embeds"]), 1)
            embed = card["embeds"][0]
            self.assertLessEqual(len(embed["title"]), 80)
            self.assertLessEqual(len(embed["description"]), 300)
            self.assertLessEqual(len(embed["fields"]), 4)
            for forbidden in ("untrusted.invalid", "10.88.0.1", "@everyone", "<@&123>", "Build passed", "Service healthy", "/a/grafana-oncall-app/"):
                self.assertNotIn(forbidden, json.dumps(card))
        real, drill_firing, drill_closed, manual_without_context, fallback = cards
        self.assertTrue(real["content"].startswith("FIRING"))
        self.assertTrue(drill_firing["content"].startswith("DRILL · FIRING"))
        self.assertTrue(drill_closed["content"].startswith("DRILL · RESOLVED"))
        self.assertTrue(drill_firing["embeds"][0]["title"].startswith("DRILL · FIRING"))
        self.assertTrue(drill_closed["embeds"][0]["title"].startswith("DRILL · RESOLVED"))
        self.assertIn("closed in OnCall", drill_closed["embeds"][0]["description"])
        self.assertEqual(real["embeds"][0]["timestamp"], "2026-12-07T20:03:55Z")
        self.assertEqual(drill_closed["embeds"][0]["timestamp"], "2026-12-07T20:04:54Z")
        for card in (real, drill_firing, drill_closed):
            self.assertEqual(card["embeds"][0]["url"], reconcile.RULE_URL)
            self.assertEqual(card["embeds"][0]["footer"]["text"], "OnCall group " + group)
        self.assertTrue(manual_without_context["content"].startswith("RESOLVED"))
        for card in (manual_without_context, fallback):
            self.assertEqual(card["embeds"][0]["url"], reconcile.RULE_URL)
            self.assertNotIn("timestamp", card["embeds"][0])
            self.assertNotIn("footer", card["embeds"][0])
