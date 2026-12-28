"""Ensure disposable OpenTofu tests cannot enter the production wrapper path."""

import os
from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
WRAPPER = ROOT / "scripts/tofu.sh"


class FixtureWrapperTests(unittest.TestCase):
    def test_fixture_mode_has_explicit_command_and_drops_production_credentials(self):
        with tempfile.TemporaryDirectory(prefix=".passkey-test-", dir=ROOT / "terraform") as directory:
            fixture = Path(directory)
            binary = fixture / "bin"
            binary.mkdir()
            fake = binary / "tofu"
            fake.write_text(
                '#!/bin/sh\n'
                'test -z "${PG_CONN_STR+x}${TF_VAR_authentik_token+x}${TF_VAR_grafana_token+x}" || exit 71\n'
                'printf "%s\\n" "$@"\n'
            )
            fake.chmod(0o700)
            env = dict(os.environ, PATH=str(binary) + os.pathsep + os.environ["PATH"],
                       PG_CONN_STR="synthetic-production-marker", TF_VAR_authentik_token="marker",
                       TF_VAR_grafana_token="marker")
            result = subprocess.run([str(WRAPPER), "--test-fixture-dir", directory, "--", "plan"],
                                    env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0)
            self.assertEqual(result.stdout.splitlines(), ["-chdir=" + directory, "plan"])
            for args in [[], ["--refresh-generated-secrets", "--", "plan"]]:
                result = subprocess.run([str(WRAPPER), "--test-fixture-dir", directory, *args],
                                        env=env, capture_output=True, text=True)
                self.assertEqual(result.returncode, 2)

    def test_large_vault_extraction_reaches_init_without_sigpipe(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            (home / "env").mkdir()
            (home / "env/grafana.env").write_text("GRAFANA_SERVICE_TOKEN=synthetic-grafana\n")
            binary = home / "bin"
            binary.mkdir()
            vault = binary / "ansible-vault"
            vault.write_text(
                '#!/usr/bin/env python3\n'
                'print("authentik_api_token: synthetic-authentik")\n'
                'print("authentik_postgresql_password: synthetic-postgres")\n'
                'print("# filler " + "x" * 1048576)\n'
                'print("authentik_postgresql_password: duplicate-must-not-win")\n'
            )
            vault.chmod(0o700)
            tofu = binary / "tofu"
            tofu.write_text(
                '#!/usr/bin/env python3\n'
                'import os, sys\n'
                'assert sys.argv[2:] == ["init", "-reconfigure", "-upgrade"]\n'
                'assert os.environ["TF_VAR_authentik_token"] == "synthetic-authentik"\n'
                'assert os.environ["TF_VAR_grafana_token"] == "synthetic-grafana"\n'
                'assert os.environ["PG_CONN_STR"] == '
                '"postgres://terraform:synthetic-postgres@habiki.net.scetrov.live:5433/terraform_state?sslmode=verify-full&sslrootcert=/etc/ssl/certs/ca-certificates.crt"\n'
                'print("reached-mocked-init")\n'
                'sys.exit(73)\n'
            )
            tofu.chmod(0o700)
            env = {"HOME": str(home), "PATH": str(binary) + os.pathsep + os.environ["PATH"]}
            result = subprocess.run([str(WRAPPER), "--refresh-generated-secrets"],
                                    env=env, capture_output=True, text=True, timeout=10)
            # The sentinel stops before outputs or any generated-secret writes.
            self.assertEqual(result.returncode, 73)
            self.assertEqual(result.stdout.strip(), "")
            self.assertEqual(result.stderr.strip(), "reached-mocked-init")

    def test_production_directory_cannot_be_used_as_a_fixture(self):
        result = subprocess.run([str(WRAPPER), "--test-fixture-dir", str(ROOT / "terraform"), "--", "plan"],
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 2)
        self.assertIn("terraform/.passkey-test-*", result.stderr)

    def test_fmt_does_not_acquire_a_machine_token(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            binary = home / "bin"
            binary.mkdir()
            tofu = binary / "tofu"
            tofu.write_text("#!/bin/sh\nprintf '%s\\n' \"$@\"\n")
            tofu.chmod(0o700)
            broker = binary / "python3"
            broker.write_text("#!/bin/sh\nexit 91\n")
            broker.chmod(0o700)
            env = {"HOME": str(home), "PATH": str(binary) + os.pathsep + os.environ["PATH"]}
            result = subprocess.run([str(WRAPPER), "--", "fmt", "-check"], env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0)
            self.assertEqual(result.stdout.splitlines(), ["fmt", "-check"])

    def test_wrapper_does_not_retrieve_the_native_garage_token(self):
        text = WRAPPER.read_text()
        self.assertNotIn("extract_secret garage_admin", text)
        garage_broker = text.split("prepare_garage_broker() {", 1)[1].split("refresh_generated_secrets() {", 1)[0]
        self.assertNotIn("ssh ", garage_broker)
        self.assertIn("unset GARAGE_TOKEN GARAGE_ADMIN_TOKEN", text)

    def test_oncall_transport_is_forward_only_and_scoped(self):
        text = WRAPPER.read_text()
        oncall = text.split('if [[ "$HABIKI_ONCALL" == true ]]; then', 1)[1].split('\nfi\n', 1)[0]
        self.assertIn('plan -target=grafana_rule_group.sui_shadow', oncall)
        self.assertIn('run_with_oncall_tunnel', oncall)
        self.assertNotIn('prepare_garage_broker', oncall)

    def test_oncall_tunnel_lifecycle(self):
        # Exercise the production branches in an empty tree with no real state or credentials.
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            binary = home / 'bin'
            binary.mkdir()
            wrapper = binary / 'wrapper'
            wrapper.write_text(WRAPPER.read_text())
            (home / 'env').mkdir()
            (home / 'env/grafana.env').write_text('GRAFANA_SERVICE_TOKEN=synthetic\n')
            (binary / 'ansible-vault').write_text(
                '#!/bin/sh\necho "authentik_api_token: synthetic"\n'
                'echo "authentik_postgresql_password: synthetic"\n')
            (binary / 'ssh').write_text('''#!/bin/sh
case "$*" in
  *"-O exit habiki") echo close >> "$HOME/events" ;;
  *"ExitOnForwardFailure=yes"*"-M -fN -L 127.0.0.1:11808:127.0.0.1:18080 habiki")
    echo open >> "$HOME/events"
    exit "${SSH_RC:-0}" ;;
  *) exit 99 ;;
esac
''')
            (binary / 'tofu').write_text('''#!/bin/sh
echo "$2" >> "$HOME/events"
case "$2" in
  plan|apply) test -z "$TF_LOG$GRAFANA_URL$GRAFANA_ONCALL_ACCESS_TOKEN" || exit 98
              exit "${TOFU_RC:-0}" ;;
  output) exit 73 ;;
esac
''')
            for executable in binary.iterdir():
                executable.chmod(0o700)
            events = home / 'events'

            def check(args, code, expected, **extra):
                events.write_text('')
                env = dict(HOME=directory, PATH=str(binary) + os.pathsep + os.environ['PATH'],
                           TF_LOG='DEBUG', GRAFANA_URL='override', GRAFANA_ONCALL_ACCESS_TOKEN='override', **extra)
                result = subprocess.run([wrapper, *args], env=env, capture_output=True, text=True, timeout=10)
                self.assertEqual(result.returncode, code, result.stderr)
                self.assertEqual(events.read_text().splitlines(), expected.split())

            check(['--', 'plan'], 0, 'init open plan close')
            check(['--', 'plan'], 2, 'init open plan close', TOFU_RC='2')
            check(['--', 'apply'], 1, 'init open apply close', TOFU_RC='1')
            # Stop at output: successful apply must close SSH before refreshing secrets.
            check([], 73, 'init open apply close output')
            check(['--', 'apply'], 255, 'init open close', SSH_RC='255')
            check(['--', 'apply'], 2, '', TF_CLI_ARGS_apply='-refresh-only')
            check(['--', 'output'], 73, 'init output')
            check(['--habiki-oncall', '--', 'plan'], 0, 'init open plan close')
            check(['--habiki-oncall', '--', 'plan', '-destroy'], 2, 'init')
            check(['--habiki-oncall', '--', 'apply', '-auto-approve'], 2, 'init')

    def test_production_symlink_cannot_escape_fixture_prefix(self):
        with tempfile.TemporaryDirectory(prefix=".passkey-test-", dir=ROOT / "terraform") as directory:
            link = Path(directory) / "escape"
            link.symlink_to(ROOT / "terraform", target_is_directory=True)
            result = subprocess.run([str(WRAPPER), "--test-fixture-dir", str(link), "--", "plan"],
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 2)


if __name__ == "__main__":
    unittest.main()
