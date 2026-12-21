"""Ensure declarative Grafana installs its split datasource plugins."""

import json
from pathlib import Path
import shutil
import subprocess
import unittest

ROOT = Path(__file__).resolve().parents[2]


@unittest.skipUnless(shutil.which("nix-instantiate"), "Nix evaluation requires nix-instantiate")
class GrafanaDatasourcePluginTests(unittest.TestCase):
    def test_split_datasources_match_grafana_version(self):
        result = subprocess.run(
            ["nix-instantiate", "--eval", "--strict", "--json", "--expr", "import ./tests/grafana-eval.nix {}"],
            cwd=ROOT, capture_output=True, text=True, timeout=120, check=True,
        )
        config = json.loads(result.stdout)
        self.assertTrue({"loki", "prometheus", "tempo"}.issubset(config["datasourceTypes"]))
        major, minor = (int(part) for part in config["version"].split(".")[:2])
        required = {"loki", "prometheus", "tempo", "grafana-pyroscope-datasource"}
        if (major, minor) >= (13, 3):
            self.assertTrue(required.issubset(set(config["plugins"])), config["plugins"])
        else:
            self.assertFalse(required.intersection(config["plugins"]))


if __name__ == "__main__":
    unittest.main()
