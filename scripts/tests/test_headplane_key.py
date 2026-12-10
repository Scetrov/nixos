"""Isolated tests for Headplane API credential creation and rotation."""
import os
from pathlib import Path
import subprocess
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "src/roles/nixos/files/etc/nixos/modules/headplane-key.sh"


class HeadplaneKeyTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.key = self.root / "protected" / "api-key"
        self.calls = self.root / "calls"
        self.headscale = self.executable("headscale", """#!/bin/sh
printf 'create\\n' >> "$TEST_CALLS"
if [ "${TEST_FAIL:-}" = 1 ]; then exit 1; fi
if [ "${TEST_FAIL:-}" = invalid ]; then printf '{}\\n'; exit 0; fi
printf '"fixture-key"\\n'
""")
        self.systemctl = self.executable("systemctl", """#!/bin/sh
printf '%s\\n' "$*" >> "$TEST_CALLS"
exit 0
""")
        self.executable("sleep", "#!/bin/sh\nexit 0\n")
        self.env = os.environ | {
            "HEADPLANE_KEY_PATH": str(self.key),
            "HEADSCALE_BIN": str(self.headscale),
            "JQ_BIN": "jq",
            "SYSTEMCTL_BIN": str(self.systemctl),
            "TEST_CALLS": str(self.calls),
            "PATH": f"{self.root}:{os.environ['PATH']}",
        }

    def executable(self, name, content):
        path = self.root / name
        path.write_text(content)
        path.chmod(0o755)
        return path

    def run_script(self):
        return subprocess.run(["bash", str(SCRIPT)], env=self.env, capture_output=True, text=True, timeout=20)

    def test_create_and_reuse_without_exposing_key(self):
        first = self.run_script()
        self.assertEqual(first.returncode, 0, first.stderr)
        self.assertEqual(self.key.read_text().strip(), "fixture-key")
        self.assertEqual(self.key.stat().st_mode & 0o777, 0o400)
        self.assertNotIn("fixture-key", first.stdout + first.stderr)
        self.assertEqual(self.run_script().returncode, 0)
        self.assertEqual(self.calls.read_text().count("create\n"), 1)
        self.assertIn("try-restart --no-block headplane.service", self.calls.read_text())

    def test_rotation_failure_preserves_existing_key(self):
        self.assertEqual(self.run_script().returncode, 0)
        old_time = time.time() - 61 * 86400
        os.utime(self.key, (old_time, old_time))
        self.env["TEST_FAIL"] = "1"
        result = self.run_script()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.key.read_text().strip(), "fixture-key")
        self.assertEqual(list(self.key.parent.glob(".api-key.*")), [])

    def test_invalid_response_never_replaces_existing_key(self):
        self.assertEqual(self.run_script().returncode, 0)
        old_time = time.time() - 61 * 86400
        os.utime(self.key, (old_time, old_time))
        self.env["TEST_FAIL"] = "invalid"
        result = self.run_script()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.key.read_text().strip(), "fixture-key")
        self.assertEqual(list(self.key.parent.glob(".api-key.*")), [])

    def test_old_key_rotates(self):
        self.assertEqual(self.run_script().returncode, 0)
        old_time = time.time() - 61 * 86400
        os.utime(self.key, (old_time, old_time))
        self.assertEqual(self.run_script().returncode, 0)
        self.assertEqual(self.calls.read_text().count("create\n"), 2)


if __name__ == "__main__":
    unittest.main()
