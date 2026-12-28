"""Exercise Authentik host selection without contacting hosts or running OpenTofu."""

import json
from pathlib import Path
import subprocess
import unittest

import yaml


ROOT = Path(__file__).resolve().parents[2]


class AuthentikSchedulingTests(unittest.TestCase):
    def test_full_play_runs_controller_tasks_only_for_habiki(self):
        role = ROOT / "src/roles/authentik-config/tasks/main.yml"
        block = yaml.safe_load(role.read_text())[0]
        tasks = block["block"]
        start = next(i for i, task in enumerate(tasks) if task.get("register") == "tofu_apply_output")
        # Preserve scheduling, replacing commands and secret handling with local probes.
        probes = []
        for task in tasks[start:]:
            if task.get("delegate_to") != "localhost":
                break
            probes.append({
                "name": task["name"],
                "delegate_to": "localhost",
                "run_once": task.get("run_once", False),
                "ansible.builtin.debug": {"msg": "controller-host={{ inventory_hostname }}"},
            })
        self.assertEqual(len(probes), 4)
        play = {"hosts": "all", "gather_facts": False,
                "tasks": [{"when": block["when"], "block": probes}]}
        result = subprocess.run(
            ["ansible-playbook", "-i", "src/inventory.yml", "/dev/stdin"],
            cwd=ROOT, input=json.dumps([play]), text=True, capture_output=True, check=True,
        )
        self.assertEqual(result.stdout.count("controller-host=habiki"), len(probes), result.stdout)
        self.assertEqual(result.stdout.count("controller-host="), len(probes))
