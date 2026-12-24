import base64
import datetime as dt
import importlib.util
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import jwt
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa

SCRIPT = (Path(__file__).resolve().parents[2]
          / "src/roles/nixos/files/etc/nixos/pkgs/reapers-arsenal-sync.py")
spec = importlib.util.spec_from_file_location("reapers_sync", SCRIPT)
sync = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sync)


def git(repo, *args):
    env = {**os.environ, "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null"}
    return subprocess.check_output(["git", "-C", str(repo), *args], stderr=subprocess.PIPE, env=env).decode().strip()


class LocalSync(sync.Sync):
    def __init__(self, root):
        self.root = root
        config = root / "gitleaks.toml"
        config.write_text("[extend]\nuseDefault = true\n")
        super().__init__(root / "cache", str(config), {"source": 111, "destination": 222})

    def authorize(self, role, name, repository_id, permissions):
        self.tokens[role] = role + "-fixture"
        sync.require_repository(role, name, repository_id, self.tokens[role])

    def remote(self, role):
        return str(self.root / role)

    def git(self, *args, role=None, **kwargs):
        return super().git(*args, **kwargs)


class SyncTests(unittest.TestCase):
    def setUp(self):
        self.assertIsNotNone(shutil.which("gitleaks"), "install Gitleaks before running the sync tests")
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.source = self.root / "source"
        self.dest = self.root / "destination"
        self.source.mkdir()
        self.dest.mkdir()
        git(self.source, "init", "--initial-branch=main")
        git(self.source, "config", "user.name", "Fixture")
        git(self.source, "config", "user.email", "fixture@example.invalid")
        git(self.source, "config", "commit.gpgsign", "false")
        git(self.dest, "init", "--bare", "--initial-branch=main")
        self.baseline = self.commit("assessed")
        self.worker = LocalSync(self.root)
        self.api = {
            f"/repos/{sync.SOURCE}": {"id": sync.SOURCE_ID, "full_name": sync.SOURCE, "visibility": "private", "fork": False},
            f"/repos/{sync.DESTINATION}": {"id": 123, "full_name": sync.DESTINATION, "visibility": "private", "fork": False},
            f"/repos/{sync.DESTINATION}/actions/permissions": {"enabled": False},
        }

        def api(role, path, bearer):
            self.assertEqual(bearer, role + "-fixture")
            self.assertEqual(role, "source" if path == f"/repos/{sync.SOURCE}" else "destination")
            return self.api[path]

        for context in (patch.object(sync, "BASELINE", self.baseline), patch.object(sync, "github", side_effect=api)):
            context.start()
            self.addCleanup(context.stop)

    def commit(self, content, message="fixture", filename="app.txt"):
        (self.source / filename).write_text(content + "\n")
        git(self.source, "add", "--", filename)
        git(self.source, "commit", "-m", message)
        return git(self.source, "rev-parse", "HEAD")

    def refs(self):
        return git(self.dest, "for-each-ref", "--format=%(refname) %(objectname)")

    def test_only_main_moves_and_contributor_refs_survive(self):
        git(self.source, "branch", "unshared")
        git(self.source, "tag", "unshared")
        git(self.source, "update-ref", "refs/pull/1/head", self.baseline)
        self.worker.run(123)
        self.assertEqual(self.refs(), f"refs/heads/main {self.baseline}")
        git(self.dest, "branch", "contribution", self.baseline)
        git(self.dest, "tag", "local-only", self.baseline)
        new = self.commit("clean update")
        self.worker.run(123)
        self.worker.run(123)
        self.assertEqual(self.refs().splitlines(), [f"refs/heads/contribution {self.baseline}",
                                                    f"refs/heads/main {new}",
                                                    f"refs/tags/local-only {self.baseline}"])

    def test_public_actions_enabled_and_identity_change_block_publication(self):
        for path, key, value, message in (
            (f"/repos/{sync.DESTINATION}", "visibility", "public", "approved independent private"),
            (f"/repos/{sync.DESTINATION}", "id", 456, "approved independent private"),
            (f"/repos/{sync.DESTINATION}/actions/permissions", "enabled", True, "Actions must be disabled"),
        ):
            with self.subTest(key=key), patch.dict(self.api[path], {key: value}):
                with self.assertRaisesRegex(sync.Blocked, message):
                    self.worker.run(123)
                self.assertEqual(self.refs(), "")

    def test_divergent_destination_main_stops_without_force_push(self):
        self.worker.run(123)
        other = self.commit("destination-only change")
        git(self.source, "push", str(self.dest), sync.MAIN)
        git(self.source, "reset", "--hard", self.baseline)
        self.commit("source-only change")
        with self.assertRaisesRegex(sync.Blocked, "destination main diverged"):
            self.worker.run(123)
        self.assertEqual(self.refs(), f"refs/heads/main {other}")

    def test_source_rewind_stops(self):
        new = self.commit("published work")
        self.worker.run(123)
        git(self.source, "reset", "--hard", self.baseline)
        with self.assertRaisesRegex(sync.Blocked, "source main rewound"):
            self.worker.run(123)
        self.assertEqual(self.refs(), f"refs/heads/main {new}")

    def test_history_scan_catches_removed_secret_and_ignores_inline_allowlist(self):
        canary = "ghp_" + "AbCd0123" * 4 + "XyZ9"
        self.commit(f"token = {canary} # gitleaks:allow")
        self.commit("clean tip")
        with self.assertRaisesRegex(sync.Blocked, "potential secrets"):
            self.worker.run(123)
        self.assertEqual(self.refs(), "")

    def test_commit_message_scan_blocks(self):
        self.commit("clean content", "token=" + "ghp_" + "AbCd0123" * 4 + "XyZ9")
        with self.assertRaisesRegex(sync.Blocked, "potential secrets"):
            self.worker.run(123)
        self.assertEqual(self.refs(), "")

    def test_merge_resolution_is_scanned(self):
        git(self.source, "switch", "-c", "topic")
        self.commit("topic work", filename="topic.txt")
        git(self.source, "switch", "main")
        git(self.source, "merge", "--no-ff", "--no-commit", "topic")
        self.commit("token=" + "ghp_" + "AbCd0123" * 4 + "XyZ9")
        with self.assertRaisesRegex(sync.Blocked, "potential secrets"):
            self.worker.run(123)
        self.assertEqual(self.refs(), "")


class AppTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
        cls.pem = cls.key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.TraditionalOpenSSL,
                                        serialization.NoEncryption())

    def setUp(self):
        self.installation = {"id": 42, "app_id": 111, "suspended_at": None}
        self.permissions = {"contents": "write", "workflows": "write", "administration": "read"}
        self.response = {"token": "fixture-token", "expires_at": (
            dt.datetime.now(dt.timezone.utc) + dt.timedelta(hours=1)).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "permissions": {**self.permissions, "metadata": "read"}, "repositories": [{"id": 123}]}

    def mint(self, key=None):
        def github(role, endpoint, bearer, payload=None):
            self.assertEqual(role, "destination")
            claims = jwt.decode(bearer, self.key.public_key(), algorithms=["RS256"], issuer="111")
            self.assertEqual(claims["exp"] - claims["iat"], 600)
            if endpoint == f"/repos/{sync.DESTINATION}/installation":
                self.assertIsNone(payload)
                return self.installation
            self.assertEqual(endpoint, "/app/installations/42/access_tokens")
            self.assertEqual(payload, {"repository_ids": [123], "permissions": self.permissions})
            return self.response

        with patch.object(sync, "github", side_effect=github):
            return sync.installation_token("destination", 111, key or self.pem, sync.DESTINATION,
                                           123, self.permissions)

    def test_jwt_and_scoped_installation_token(self):
        self.assertEqual(self.mint(), self.response["token"])

    def test_invalid_key_or_installation_rejected(self):
        with self.assertRaisesRegex(sync.Blocked, "invalid .* App private key"):
            self.mint(b"not a PEM")
        for key, wrong in (("app_id", 222), ("suspended_at", "2026-01-01")):
            with self.subTest(key=key), patch.dict(self.installation, {key: wrong}):
                with self.assertRaisesRegex(sync.Blocked, "unexpected or suspended"):
                    self.mint()

    def test_unexpected_token_scope_permissions_or_expiry_rejected(self):
        for key, wrong in (("repositories", [{"id": 456}]),
                           ("permissions", {**self.permissions, "issues": "write"}),
                           ("expires_at", "2026-01-01T00:00:00Z")):
            with self.subTest(key=key), patch.dict(self.response, {key: wrong}):
                with self.assertRaisesRegex(sync.Blocked, "installation token"):
                    self.mint()

    def test_git_scopes_in_memory_authorization_to_github_per_role(self):
        worker = sync.Sync(Path("."), "unused", {"source": 111, "destination": 222})
        worker.tokens = {"source": "source-fixture", "destination": "destination-fixture"}
        for role in worker.tokens:
            with self.subTest(role=role), patch.object(sync.subprocess, "run") as run:
                run.return_value.returncode = 0
                worker.git("ls-remote", worker.remote(role), role=role)
                command = run.call_args.args[0]
                env = run.call_args.kwargs["env"]
                self.assertNotIn(worker.tokens[role], " ".join(map(str, command)))
                self.assertEqual(env["GIT_CONFIG_KEY_0"], "http.https://github.com/.extraHeader")
                header = base64.b64encode(f"x-access-token:{worker.tokens[role]}".encode()).decode()
                self.assertEqual(env["GIT_CONFIG_VALUE_0"], "Authorization: Basic " + header)
                self.assertIn("http.followRedirects=false", command)
                self.assertNotIn("GIT_CONFIG_VALUE_0", worker.env)


if __name__ == "__main__":
    unittest.main()
