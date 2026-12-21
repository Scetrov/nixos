"""Keep Pyroscope's internal gRPC clients on its own listener."""

import json
from pathlib import Path
import shutil
import subprocess
import unittest

ROOT = Path(__file__).resolve().parents[2]


@unittest.skipUnless(shutil.which("nix-instantiate"), "Nix evaluation requires nix-instantiate")
class PyroscopeConfigurationTests(unittest.TestCase):
    def test_internal_clients_use_the_pyroscope_listener(self):
        result = subprocess.run(
            ["nix-instantiate", "--eval", "--strict", "--json", "--expr", "import ./tests/pyroscope-eval.nix {}"],
            cwd=ROOT, capture_output=True, text=True, timeout=120, check=True,
        )
        config = json.loads(result.stdout)
        settings = config["settings"]
        self.assertEqual(settings["server"]["grpc_listen_port"], 4041)
        if int(config["version"].split(".")[0]) >= 2:
            self.assertEqual(settings["metastore"]["address"], "127.0.0.1:4041")
            self.assertEqual(settings["query_backend"]["address"], "127.0.0.1:4041")
        else:
            self.assertNotIn("metastore", settings)
            self.assertNotIn("query_backend", settings)


if __name__ == "__main__":
    unittest.main()
