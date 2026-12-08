"""Run the provisioned readiness expression and pending window in promtool.

This fixtures PromQL and timing, not Grafana execution errors or delivery.
Requires nix-instantiate and promtool on PATH.
"""

import json
import subprocess
import tempfile
import unittest
from pathlib import Path


class AuthentikReadinessTest(unittest.TestCase):
    def test_sustained_failures_and_recovery(self):
        evaluated = json.loads(subprocess.check_output([
            "nix-instantiate", "--eval", "--strict", "--json",
            str(Path(__file__).with_name("authentik-readiness-eval.nix")),
        ]))
        rule = evaluated["rule"]
        interval = evaluated["interval"]
        title = rule["title"]
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            rules_path = root / "rules.yml"
            tests_path = root / "test.yml"
            rules_path.write_text(json.dumps({"groups": [{
                "name": "readiness-fixture", "interval": interval, "rules": [{
                    "alert": title,
                    "expr": f'({rule["data"][0]["model"]["expr"]}) > 0',
                    "for": rule["for"], "labels": rule["labels"],
                }],
            }]}))

            def scenario(values, checks):
                return {
                    "interval": interval,
                    "input_series": [{
                        "series": 'probe_success{job="authentik-edge",service="authentik"}',
                        "values": values,
                    }],
                    "alert_rule_test": [{
                        "eval_time": at, "alertname": title,
                        "exp_alerts": [{"exp_labels": rule["labels"]}] if firing else [],
                    } for at, firing in checks],
                }

            tests_path.write_text(json.dumps({
                "rule_files": [str(rules_path)], "evaluation_interval": interval,
                "tests": [
                    scenario("1 0 0 1 1 1 1", [("0m", False), ("2m", False), ("6m", False)]),
                    scenario("1 0 0 0 0 0 0 1", [("5m", False), ("6m", True), ("7m", False)]),
                    # A stale marker models Prometheus ending the scraped series.
                    scenario("1 stale _ _ _ _ _ 1", [("5m", False), ("6m", True), ("7m", False)]),
                    scenario("1 0 0 stale _ _ _ 1", [("5m", False), ("6m", True), ("7m", False)]),
                ],
            }))
            subprocess.run(["promtool", "test", "rules", str(tests_path)], check=True)


if __name__ == "__main__":
    unittest.main()
