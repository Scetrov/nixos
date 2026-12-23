"""Opt-in Tempo trace/restart check in a disposable Linux network namespace."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
import urllib.error
import urllib.request

ROOT = Path(__file__).resolve().parents[2]
TRACE_ID = "0123456789abcdef0123456789abcdef"


def integration_worker():
    # The namespace has no host network interfaces, routes, or listeners.
    subprocess.run(["ip", "link", "set", "lo", "up"], check=True)
    evaluated = json.loads(os.environ["TEMPO_TEST_EVALUATED"])
    package = evaluated["package"]

    with tempfile.TemporaryDirectory(prefix="tempo-integration-") as directory:
        root = Path(directory)
        # Preserve the evaluated settings except for all persistent paths.
        settings = json.loads(json.dumps(evaluated["settings"]).replace("/var/lib/tempo", str(root / "data")))
        config = root / "config.json"
        config.write_text(json.dumps(settings))
        log = root / "tempo.log"
        process = None

        def stop():
            nonlocal process
            if process is not None:
                process.terminate()
                try:
                    process.wait(timeout=15)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait(timeout=30)
                process = None

        def start():
            nonlocal process
            with log.open("ab") as output:
                process = subprocess.Popen([str(Path(package) / "bin/tempo"), f"-config.file={config}"],
                                           stdout=output, stderr=subprocess.STDOUT, cwd=root)
            wait_for(lambda: request("http://127.0.0.1:3200/ready"), "Tempo readiness")

        def request(url, data=None):
            req = urllib.request.Request(url, data=data, headers={"Content-Type": "application/json", "Accept": "application/json"})
            with urllib.request.urlopen(req, timeout=2) as response:
                return response.read()

        def wait_for(check, description):
            deadline = time.monotonic() + 90
            while time.monotonic() < deadline:
                if process is not None and process.poll() is not None:
                    raise RuntimeError(f"Tempo exited during {description}:\n{log.read_text()}")
                try:
                    return check()
                except (OSError, urllib.error.URLError):
                    time.sleep(1)
            raise RuntimeError(f"Timed out waiting for {description}:\n{log.read_text()}")

        try:
            start()
            span = {"resourceSpans": [{"scopeSpans": [{"spans": [{
                "traceId": TRACE_ID, "spanId": "0123456789abcdef", "name": "tempo-integration",
                "startTimeUnixNano": str(time.time_ns()), "endTimeUnixNano": str(time.time_ns() + 1000000),
            }]}]}]}
            request("http://127.0.0.1:14318/v1/traces", json.dumps(span).encode())
            url = f"http://127.0.0.1:3200/api/traces/{TRACE_ID}"
            if b"tempo-integration" not in wait_for(lambda: request(url), "trace ingestion"):
                raise RuntimeError("Ingested trace does not contain tempo-integration span")
            # Request a shutdown, with a bounded forced-stop fallback.
            stop()
            start()
            if b"tempo-integration" not in wait_for(lambda: request(url), "trace after restart"):
                raise RuntimeError("Trace after restart does not contain tempo-integration span")
        finally:
            stop()


class TempoIntegrationTests(unittest.TestCase):
    @unittest.skipUnless(os.environ.get("TEMPO_INTEGRATION") == "1", "set TEMPO_INTEGRATION=1 to run isolated Tempo integration")
    def test_trace_survives_restart_in_network_namespace(self):
        for command in ("unshare", "ip", "nix-build", "nix-instantiate"):
            self.assertIsNotNone(shutil.which(command), f"{command} is required")
        evaluated = json.loads(subprocess.run(
            ["nix-instantiate", "--eval", "--strict", "--json", "--expr", "import ./tests/tempo-eval.nix {}"],
            cwd=ROOT, capture_output=True, text=True, check=True, timeout=120,
        ).stdout)
        self.assertGreaterEqual(int(evaluated["version"].split(".")[0]), 3, "integration check requires Tempo 3")
        package = subprocess.run(
            ["nix-build", "<nixpkgs>", "-A", "tempo", "--no-out-link"],
            cwd=ROOT, capture_output=True, text=True, check=True, timeout=1800,
        ).stdout.strip()
        self.assertEqual(package, evaluated["package"])
        env = dict(os.environ, TEMPO_TEST_EVALUATED=json.dumps(evaluated))
        subprocess.run(["unshare", "--user", "--map-root-user", "--net", sys.executable, __file__, "--worker"],
                       cwd=ROOT, env=env, check=True)


if __name__ == "__main__":
    if sys.argv[1:] == ["--worker"]:
        integration_worker()
    else:
        unittest.main()
