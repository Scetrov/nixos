"""Check Tempo configuration across the 2.x to 3.x migration."""

import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


@unittest.skipUnless(shutil.which("nix-instantiate"), "Nix evaluation requires nix-instantiate")
class TempoConfigurationTests(unittest.TestCase):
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
            binary = Path(evaluated["package"]) / "bin/tempo"
            if binary.exists():
                with tempfile.TemporaryDirectory() as directory:
                    fixture = Path(directory) / "config.json"
                    fixture.write_text(json.dumps(settings))
                    subprocess.run([str(binary), f"-config.file={fixture}", "-config.verify=true"],
                                   capture_output=True, text=True, timeout=30, check=True)

    def test_alloy_receives_standard_otlp_and_exports_to_tempo_backend(self):
        source = (ROOT / "src/roles/nixos/files/etc/nixos/modules/alloy.nix").read_text()
        receiver = source.split('otelcol.receiver.otlp "ingest" {', 1)[1].split('otelcol.exporter.otlphttp "tempo" {', 1)[0]
        exporter = source.split('otelcol.exporter.otlphttp "tempo" {', 1)[1].split('\n    }', 1)[0]
        self.assertIn('endpoint = "127.0.0.1:4317"', receiver)
        self.assertIn('endpoint = "127.0.0.1:4318"', receiver)
        self.assertIn('endpoint = "http://127.0.0.1:14318"', exporter)


if __name__ == "__main__":
    unittest.main()
