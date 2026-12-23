"""Check Tempo configuration across the 2.x to 3.x migration."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


class TempoConfigurationTests(unittest.TestCase):
    @unittest.skipUnless(shutil.which("nix-instantiate"), "Nix evaluation requires nix-instantiate")
    def test_configuration_matches_tempo_major_version(self):
        result = subprocess.run(
            ["nix-instantiate", "--eval", "--strict", "--json", "--expr", "import ./tests/tempo-eval.nix {}"],
            cwd=ROOT, capture_output=True, text=True, timeout=120, check=True,
        )
        evaluated = json.loads(result.stdout)
        settings = evaluated["settings"]
        self.assertEqual(settings["storage"]["trace"]["local"]["path"], "/var/lib/tempo/blocks")
        self.assertEqual(settings["storage"]["trace"]["wal"]["path"], "/var/lib/tempo/wal")
        receivers = settings["distributor"]["receivers"]["otlp"]["protocols"]
        self.assertEqual(receivers["grpc"]["endpoint"], "127.0.0.1:14317")
        self.assertEqual(receivers["http"]["endpoint"], "127.0.0.1:14318")
        if int(evaluated["version"].split(".")[0]) < 3:
            self.assertEqual(settings["ingester"]["max_block_duration"], "5m")
            self.assertEqual(settings["compactor"]["compaction"]["block_retention"], "168h")
            self.assertNotIn("backend_scheduler", settings)
        else:
            self.assertNotIn("ingester", settings)
            self.assertNotIn("compactor", settings)
            self.assertEqual(settings["backend_scheduler"]["provider"]["compaction"]["compaction"]["block_retention"], "168h")
            self.assertEqual(settings["backend_worker"]["compaction"]["block_retention"], "168h")
            self.assertEqual(settings["backend_scheduler"]["local_work_path"], "/var/lib/tempo/backend-scheduler")
            self.assertEqual(settings["live_store"]["wal"]["path"], "/var/lib/tempo/live-store/wal")
            self.assertEqual(settings["live_store"]["shutdown_marker_dir"], "/var/lib/tempo/live-store/shutdown-marker")

    @unittest.skipUnless(os.environ.get("TEMPO_PACKAGE_VERIFY") == "1", "set TEMPO_PACKAGE_VERIFY=1 to build and verify the Tempo package")
    def test_tempo_3_package_accepts_evaluated_configuration(self):
        for command in ("nix-instantiate", "nix-build"):
            self.assertIsNotNone(shutil.which(command), f"{command} is required")
        evaluated = json.loads(subprocess.run(
            ["nix-instantiate", "--eval", "--strict", "--json", "--expr", "import ./tests/tempo-eval.nix {}"],
            cwd=ROOT, capture_output=True, text=True, timeout=120, check=True,
        ).stdout)
        if int(evaluated["version"].split(".")[0]) < 3:
            self.skipTest("package-backed verification targets Tempo 3")
        package = subprocess.run(
            ["nix-build", "<nixpkgs>", "-A", "tempo", "--no-out-link"],
            cwd=ROOT, capture_output=True, text=True, timeout=1800, check=True,
        ).stdout.strip()
        self.assertEqual(package, evaluated["package"])
        with tempfile.TemporaryDirectory() as directory:
            fixture = Path(directory) / "config.json"
            fixture.write_text(json.dumps(evaluated["settings"]))
            command = [str(Path(package) / "bin/tempo"), f"-config.file={fixture}", "-config.verify=true"]
            subprocess.run(command, capture_output=True, text=True, timeout=30, check=True)
            invalid = dict(evaluated["settings"], tempo_invalid_test_field=True)
            fixture.write_text(json.dumps(invalid))
            self.assertNotEqual(subprocess.run(command, capture_output=True, text=True, timeout=30).returncode, 0)

    def test_package_verification_fails_when_nix_is_unavailable(self):
        env = dict(os.environ, PATH="", TEMPO_PACKAGE_VERIFY="1")
        result = subprocess.run(
            [sys.executable, __file__, "TempoConfigurationTests.test_tempo_3_package_accepts_evaluated_configuration"],
            cwd=ROOT, env=env, capture_output=True, text=True, timeout=30,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("nix-instantiate is required", result.stderr)

    def test_alloy_receives_standard_otlp_and_exports_to_tempo_backend(self):
        source = (ROOT / "src/roles/nixos/files/etc/nixos/modules/alloy.nix").read_text()
        receiver = source.split('otelcol.receiver.otlp "ingest" {', 1)[1].split('otelcol.exporter.otlphttp "tempo" {', 1)[0]
        exporter = source.split('otelcol.exporter.otlphttp "tempo" {', 1)[1].split('\n    }', 1)[0]
        self.assertIn('endpoint = "127.0.0.1:4317"', receiver)
        self.assertIn('endpoint = "127.0.0.1:4318"', receiver)
        self.assertIn('endpoint = "http://127.0.0.1:14318"', exporter)


if __name__ == "__main__":
    unittest.main()
