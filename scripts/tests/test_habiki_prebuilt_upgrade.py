"""Exercise prebuilt-upgrade guardrails without touching a NixOS host."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
GUARD = ROOT / "src/roles/nixos/tasks/prebuilt-guard.yml"
SYSTEM = "/nix/store/wki0i1lg3113rgf7mb3mf08isky6fri5-nixos-system-habiki-26.11.3221.1fbe61b5b277"
NIXPKGS = "/nix/store/hb5z3q8kr5yz1j4vjyc6y4w04c8icq3n-nixos-26.11/nixos"


class WorkflowStructureTests(unittest.TestCase):
    def test_guard_precedes_deployment_roles_and_skips_unrelated_roles(self):
        playbook = (ROOT / "src/playbook.yml").read_text()
        guard = "ansible.builtin.include_tasks: roles/nixos/tasks/prebuilt-guard.yml"
        self.assertLess(playbook.index(guard), playbook.index("    - role: secrets"))
        pre_tasks = playbook[playbook.index(guard):playbook.index("  roles:", playbook.index(guard))]
        self.assertIn("tags: [always]", pre_tasks)
        self.assertIn("nixos_prebuilt_requested", pre_tasks)
        for name in ("secrets", "user-scetrov"):
            self.assertIn(f"    - role: {name}\n      when: nixos_prebuilt_system", playbook)
        tasks = (ROOT / "src/roles/nixos/tasks/main.yml").read_text()
        self.assertLess(tasks.index("Include NixOS pre-flight tasks"), tasks.index("Prepare the verified prebuilt system"))
        self.assertLess(tasks.index("Prepare the verified prebuilt system"), tasks.index("Include NixOS sync tasks"))
        for name in ("Enroll Habiki in the Headscale tailnet", "Provision Garage storage", "Include Podman Restarts"):
            block = tasks[tasks.index(f"- name: {name}"):].split("\n- name:", 1)[0]
            self.assertIn("nixos_prebuilt_system", block)


@unittest.skipUnless(shutil.which("rsync"), "rsync is required")
class NixosSyncTests(unittest.TestCase):
    def test_python_bytecode_is_excluded_without_deleting_existing_cache(self):
        sync = (ROOT / "src/roles/nixos/tasks/sync.yml").read_text()
        self.assertIn('"--exclude=__pycache__/"', sync)
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            source, target = base / "source", base / "target"
            (source / "modules/__pycache__").mkdir(parents=True)
            (target / "modules/__pycache__").mkdir(parents=True)
            (source / "modules/__pycache__/generated.pyc").write_bytes(b"fixture")
            (source / "modules/example.nix").write_text("{}\n")
            existing = target / "modules/__pycache__/existing.pyc"
            existing.write_bytes(b"existing")
            subprocess.run(["rsync", "-r", "--delete", "--exclude=*.j2", "--exclude=__pycache__/", f"{source}/", f"{target}/"], check=True, timeout=20)
            self.assertTrue(existing.exists())
            self.assertFalse((target / "modules/__pycache__/generated.pyc").exists())
            self.assertTrue((target / "modules/example.nix").exists())


@unittest.skipUnless(shutil.which("ansible-playbook"), "Ansible is required")
class PrebuiltGuardTests(unittest.TestCase):
    def run_guard(self, overrides=None, *, durable_version="26.11", limit=True, tags="nixos", host="habiki"):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory)
            (path / "inventory.yml").write_text(
                "all:\n  hosts:\n    habiki:\n      ansible_connection: local\n"
                f"      nixos_current_version: '{durable_version}'\n"
                "    other:\n      ansible_connection: local\n"
            )
            (path / "play.yml").write_text(
                "- hosts: all\n  gather_facts: false\n  tasks:\n"
                f"    - ansible.builtin.include_tasks: '{GUARD}'\n      tags: [always]\n"
            )
            variables = {
                "nixos_prebuilt_system": SYSTEM,
                "nixos_prebuilt_nixpkgs": NIXPKGS,
                "nixos_prebuilt_confirm": True,
                "nixos_prebuilt_wrapper_ack": True,
                "nixos_current_version": "26.11",
                "nixos_refresh_channels": False,
            }
            variables.update(overrides or {})
            cmd = ["ansible-playbook", "-i", str(path / "inventory.yml"), str(path / "play.yml"), "--tags", tags, "-e", json.dumps(variables)]
            if limit:
                cmd.extend(["--limit", host])
            return subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, timeout=60)

    def test_reviewed_explicit_request_is_allowed(self):
        result = self.run_guard()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_no_confirmation_is_refused(self):
        self.assertNotEqual(self.run_guard({"nixos_prebuilt_confirm": False}).returncode, 0)
        self.assertNotEqual(self.run_guard({"nixos_prebuilt_wrapper_ack": False}).returncode, 0)

    def test_unrestricted_or_other_host_is_refused(self):
        self.assertNotEqual(self.run_guard(limit=False).returncode, 0)
        self.assertNotEqual(self.run_guard(host="other").returncode, 0)

    def test_combined_tags_or_channel_refresh_is_refused(self):
        self.assertNotEqual(self.run_guard(tags="nixos,hermes").returncode, 0)
        self.assertNotEqual(self.run_guard({"nixos_refresh_channels": True}).returncode, 0)
        self.assertNotEqual(self.run_guard({"nixos_prebuild_before_switch": True}).returncode, 0)

    def test_extra_var_cannot_hide_stale_inventory(self):
        self.assertNotEqual(self.run_guard(durable_version="26.05").returncode, 0)

    def test_wrong_or_non_store_paths_are_refused(self):
        self.assertNotEqual(self.run_guard({"nixos_prebuilt_system": ""}).returncode, 0)
        self.assertNotEqual(self.run_guard({"nixos_prebuilt_system": "/tmp/system"}).returncode, 0)
        self.assertNotEqual(self.run_guard({"nixos_prebuilt_nixpkgs": "/tmp/nixpkgs"}).returncode, 0)
        self.assertNotEqual(self.run_guard({"nixos_current_version": "26.05"}).returncode, 0)


@unittest.skipUnless(shutil.which("ansible-playbook"), "Ansible is required")
class ReleaseGuardTests(unittest.TestCase):
    def run_guard(self, running, desired, *, confirmed=False):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory)
            (path / "inventory.yml").write_text("habiki ansible_connection=local\n")
            guard = ROOT / "src/roles/nixos/tasks/release-guard.yml"
            (path / "play.yml").write_text(f"- hosts: all\n  gather_facts: false\n  tasks:\n    - ansible.builtin.include_tasks: '{guard}'\n")
            variables = {"nixos_habiki_running_version": {"stdout": running}, "nixos_current_version": desired,
                         "nixos_allow_version_transition_confirm": confirmed}
            return subprocess.run(["ansible-playbook", "-i", str(path / "inventory.yml"), str(path / "play.yml"), "-e", json.dumps(variables)],
                                  cwd=ROOT, capture_output=True, text=True, timeout=60)

    def test_running_and_inventory_must_match(self):
        self.assertEqual(self.run_guard("26.05.1", "26.05").returncode, 0)
        self.assertNotEqual(self.run_guard("26.11.1", "26.05").returncode, 0)
        self.assertNotEqual(self.run_guard("26.05.1", "26.11").returncode, 0)

    def test_explicit_version_transition_is_allowed(self):
        self.assertEqual(self.run_guard("26.11.1", "26.05", confirmed=True).returncode, 0)


class PrebuiltWrapperTests(unittest.TestCase):
    def run_wrapper(self, args):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory)
            scripts = path / "scripts"
            bindir = path / "bin"
            scripts.mkdir()
            bindir.mkdir()
            shutil.copy2(ROOT / "scripts/play.sh", scripts / "play.sh")
            tofu = scripts / "tofu.sh"
            tofu.write_text('#!/usr/bin/env bash\nprintf called > "$FAKE_TOFU"\nexit 99\n')
            tofu.chmod(0o755)
            ansible = bindir / "ansible-playbook"
            ansible.write_text('#!/usr/bin/env bash\nprintf "%s\\n" "$@" > "$FAKE_ARGS"\n')
            ansible.chmod(0o755)
            env = os.environ.copy()
            env.update(PATH=f"{bindir}:{env['PATH']}", FAKE_TOFU=str(path / "tofu-called"), FAKE_ARGS=str(path / "args"))
            result = subprocess.run(["bash", str(scripts / "play.sh"), *args], cwd=path, env=env, capture_output=True, text=True, timeout=30)
            return result, (path / "tofu-called").exists(), (path / "args").read_text() if (path / "args").exists() else ""

    def test_prebuilt_wrapper_skips_secret_refresh_and_sets_safety_flags(self):
        result, tofu_called, args = self.run_wrapper(["--habiki-prebuilt", "--limit", "habiki", "--tags", "nixos"])
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertFalse(tofu_called)
        self.assertIn('"nixos_prebuilt_requested":true', args)
        self.assertIn('"nixos_prebuilt_wrapper_ack":true', args)
        self.assertIn('"nixos_refresh_channels":false', args)

    def test_unflagged_prebuilt_variables_stop_before_secret_refresh(self):
        result, tofu_called, executed = self.run_wrapper(["--limit", "habiki", "--tags", "nixos", "--", "-e", f"nixos_prebuilt_system={SYSTEM}"])
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(tofu_called)
        self.assertEqual(executed, "")

    def test_prebuilt_wrapper_rejects_widened_scope(self):
        for args in (["--habiki-prebuilt", "--tags", "nixos"],
                     ["--habiki-prebuilt", "--limit", "habiki", "--tags", "nixos,hermes"],
                     ["--habiki-prebuilt", "--limit", "habiki", "--tags", "nixos", "--", "--skip-tags", "always"],
                     ["--habiki-prebuilt", "--limit", "habiki", "--tags", "nixos", "--", "-i", "other"]):
            with self.subTest(args=args):
                result, tofu_called, executed = self.run_wrapper(args)
                self.assertNotEqual(result.returncode, 0)
                self.assertFalse(tofu_called)
                self.assertEqual(executed, "")


@unittest.skipUnless(shutil.which("ansible-playbook"), "Ansible is required")
class PrebuiltPrepareTests(unittest.TestCase):
    def run_prepare(self, *, hostname="habiki", version="26.11.3221", fail_verify=False):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory)
            bindir = path / "bin"
            bindir.mkdir()
            system = path / "candidate"
            (system / "etc").mkdir(parents=True)
            (system / "etc/hostname").write_text(hostname + "\n")
            (system / "nixos-version").write_text(version + "\n")
            for name in ("nix-store", "nix-copy-closure"):
                program = bindir / name
                program.write_text(
                    '#!/usr/bin/env bash\nif [ "$(id -u)" = 0 ]; then exit 91; fi\n'
                    'printf "%s %s\\n" "${0##*/}" "$*" >> "$FAKE_LOG"\n'
                    'if [ "${0##*/}" = nix-store ] && [ "$FAKE_FAIL_VERIFY" = 1 ]; then exit 1; fi\n'
                )
                program.chmod(0o755)
            (path / "inventory.yml").write_text("all:\n  hosts:\n    habiki:\n      ansible_connection: local\n      ansible_host: fixture.invalid\n      ansible_user: fixture\n")
            prepare = ROOT / "src/roles/nixos/tasks/prebuilt-prepare.yml"
            (path / "play.yml").write_text(f"- hosts: all\n  gather_facts: false\n  tasks:\n    - ansible.builtin.include_tasks: '{prepare}'\n")
            variables = {"ansible_become": False, "nixos_prebuilt_system": str(system),
                         "nixos_prebuilt_nixpkgs": str(path / "nixpkgs/nixos")}
            env = os.environ.copy()
            env.update(PATH=f"{bindir}:{env['PATH']}", FAKE_LOG=str(path / "commands.log"), FAKE_FAIL_VERIFY="1" if fail_verify else "0")
            result = subprocess.run(["ansible-playbook", "-i", str(path / "inventory.yml"), str(path / "play.yml"), "-e", json.dumps(variables)],
                                    cwd=ROOT, env=env, capture_output=True, text=True, timeout=90)
            return result, (path / "commands.log").read_text() if (path / "commands.log").exists() else ""

    def test_verifies_and_copies_candidate_and_pinned_source(self):
        result, log = self.run_prepare()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(log.count("nix-store --verify-path"), 3)
        self.assertIn("nix-copy-closure --to fixture@fixture.invalid", log)
        self.assertIn("nixpkgs", log)

    def test_failed_local_verification_does_not_copy(self):
        result, log = self.run_prepare(fail_verify=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("nix-copy-closure", log)

    def test_wrong_host_or_version_is_refused(self):
        for options in ({"hostname": "bullit"}, {"version": "26.05.1"}):
            with self.subTest(options=options):
                result, _ = self.run_prepare(**options)
                self.assertNotEqual(result.returncode, 0)


@unittest.skipUnless(shutil.which("ansible-playbook"), "Ansible is required")
class PrebuiltRebuildTests(unittest.TestCase):
    def run_rebuild(self, *, output=SYSTEM, prebuilt=True, channel_version="26.11.123"):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory)
            bindir = path / "bin"
            bindir.mkdir()
            log = path / "commands.log"
            scripts = {
                "git": "if [ \"$1\" = rev-parse ]; then echo 0123456789abcdef; else echo fixture; fi",
                "nix-instantiate": "if [ \"$1\" = --eval ]; then printf '\"%s\"\\n' \"$FAKE_CHANNEL_VERSION\"; else echo /nix/store/fixture.drv; fi",
                "nix-store": "printf '%s\\n' \"$FAKE_NIX_OUTPUT\"",
                "nix-channel": "printf 'nix-channel %s\\n' \"$*\" >> \"$FAKE_LOG\"",
                "nixos-rebuild": "printf 'nixos-rebuild %s\\n' \"$*\" >> \"$FAKE_LOG\"",
            }
            for name, body in scripts.items():
                target = bindir / name
                target.write_text("#!/run/current-system/sw/bin/bash\nif [ \"$(id -u)\" = 0 ]; then exit 91; fi\n" + body + "\n")
                target.chmod(0o755)
            (path / "inventory.yml").write_text("all:\n  hosts:\n    habiki:\n      ansible_connection: local\n")
            rebuild = ROOT / "src/roles/nixos/tasks/rebuild.yml"
            (path / "play.yml").write_text(
                "- hosts: all\n  gather_facts: false\n  tasks:\n"
                f"    - ansible.builtin.include_tasks: '{rebuild}'\n"
            )
            variables = {
                "ansible_become": False,
                "ansible_date_time": {"date": "2026-12-21"},
                "nixos_current_version": "26.11",
            }
            if prebuilt:
                variables.update(nixos_prebuilt_system=SYSTEM, nixos_prebuilt_nixpkgs=NIXPKGS)
            env = os.environ.copy()
            env.update(PATH=f"{bindir}:{env['PATH']}", FAKE_LOG=str(log), FAKE_NIX_OUTPUT=output, FAKE_CHANNEL_VERSION=channel_version)
            result = subprocess.run(
                ["ansible-playbook", "-i", str(path / "inventory.yml"), str(path / "play.yml"), "-e", json.dumps(variables)],
                cwd=ROOT, env=env, capture_output=True, text=True, timeout=90,
            )
            return result, log.read_text() if log.exists() else ""

    def test_exact_reviewed_output_is_used_for_switch(self):
        result, log = self.run_rebuild()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("nix-channel --add https://nixos.org/channels/nixos-26.11 nixos", log)
        self.assertIn(f"nixos-rebuild switch --store-path {SYSTEM}", log)
        self.assertNotIn("nix-channel --update", log)

    def test_drift_stops_before_channel_registration_and_switch(self):
        result, log = self.run_rebuild(output="/nix/store/different-system")
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("nix-channel", log)
        self.assertNotIn("nixos-rebuild", log)

    def test_normal_rebuild_refuses_stale_channel(self):
        result, log = self.run_rebuild(prebuilt=False, channel_version="26.05.999")
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("nixos-rebuild", log)

    def test_normal_rebuild_accepts_matching_channel(self):
        result, log = self.run_rebuild(prebuilt=False)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("nixos-rebuild switch", log)
        self.assertNotIn("--store-path", log)


if __name__ == "__main__":
    unittest.main()
