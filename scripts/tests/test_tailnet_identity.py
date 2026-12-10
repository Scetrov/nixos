"""Static regression checks for Tailnet's declarative identity boundary."""

from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[2]
SOURCE = (ROOT / "terraform/tailnet-identity.tf").read_text()


def block(kind, name):
    match = re.search(rf'(?ms)^{kind} "{name}" \{{\n(.*?)^\}}', SOURCE)
    if not match:
        raise AssertionError(f"missing {kind} {name}")
    return match.group(1)


class TailnetIdentityTests(unittest.TestCase):
    def test_immutable_owner_is_checked(self):
        user = block('data "authentik_user"', 'tailnet_owner')
        self.assertIn('self.uuid == "c719e38e-de05-413d-a3fd-5f0c346c4981"', user)
        self.assertIn("request.user.uuid", block('resource "authentik_policy_expression"', 'tailnet_owner'))

    def test_each_application_requires_group_and_owner(self):
        for app, group in (("headscale", "tailnet_enrollment"), ("headplane", "tailnet_admin")):
            with self.subTest(app=app):
                application = block('resource "authentik_application"', app)
                self.assertIn('policy_engine_mode = "all"', application)
                self.assertIn(f"authentik_group.{group}.id", block('resource "authentik_policy_binding"', f"{app}_group"))
                self.assertIn("authentik_policy_expression.tailnet_owner.id", block('resource "authentik_policy_binding"', f"{app}_owner"))

    def test_strict_redirects_and_sensitive_outputs(self):
        for app, callback in (
            ("headscale", "https://headscale.net.scetrov.live:8443/oidc/callback"),
            ("headplane", "https://tailnet.net.scetrov.live/admin/oidc/callback"),
        ):
            with self.subTest(app=app):
                provider = block('resource "authentik_provider_oauth2"', app)
                self.assertIn(callback, provider)
                self.assertIn('matching_mode     = "strict"', provider)
                self.assertIn("sensitive = true", block("output", f"{app}_oidc_client_secret"))
        self.assertIn("sensitive = true", block("output", "headplane_cookie_secret"))


if __name__ == "__main__":
    unittest.main()
