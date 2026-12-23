import hashlib
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import time
import unittest


WRAPPER = pathlib.Path(__file__).resolve().parents[1] / "src/roles/nixos/files/etc/nixos/modules/clamav-scan.py"


class ClamavScanTest(unittest.TestCase):
    def run_scan(self, output, status):
        return subprocess.run(
            [sys.executable, str(WRAPPER), sys.executable, "-c",
             "import sys; print(sys.argv[1]); sys.exit(int(sys.argv[2]))", output, str(status)],
            text=True, capture_output=True, check=False,
        )

    def test_clean_scan(self):
        result = self.run_scan("Infected files: 0", 0)
        self.assertEqual(result.returncode, 0)
        self.assertIn("signature findings=0; scan-limit findings=0; warning/error lines=0", result.stdout)

    def test_signature_and_limit_findings_are_distinct(self):
        result = self.run_scan("/tmp/a: Test.Signature FOUND\n/tmp/b: Heuristics.Limits.Exceeded.MaxFileSize FOUND\n/tmp/c: Heuristics.Limits.Exceeded.MaxScanTime FOUND", 1)
        self.assertEqual(result.returncode, 1)
        self.assertIn("signature findings=1; scan-limit findings=2; warning/error lines=0", result.stdout)
        self.assertIn("/tmp/b: Heuristics.Limits.Exceeded.MaxFileSize FOUND", result.stdout)

    def test_path_warnings_make_coverage_incomplete(self):
        result = self.run_scan("WARNING: cli_realpath: Invalid arguments", 0)
        self.assertEqual(result.returncode, 2)
        self.assertIn("warning/error lines=1; clamdscan exit=0", result.stdout)

    def test_error_exit_is_preserved(self):
        result = self.run_scan("/missing: lstat() failed: No such file or directory. ERROR", 2)
        self.assertEqual(result.returncode, 2)
        self.assertIn("warning/error lines=1; clamdscan exit=2", result.stdout)

    def test_unknown_failure_is_not_hidden(self):
        result = self.run_scan("unexpected failure", 1)
        self.assertEqual(result.returncode, 1)
        self.assertIn("clamdscan exit=1", result.stdout)

    def test_missing_scanner_fails(self):
        result = subprocess.run([sys.executable, str(WRAPPER), "/nonexistent/clamdscan"], text=True, capture_output=True)
        self.assertEqual(result.returncode, 2)
        self.assertIn("ClamAV scan error", result.stdout)


@unittest.skipUnless(os.name == "posix" and shutil.which("clamd") and shutil.which("clamdscan"),
                     "requires local clamd and clamdscan")
class ClamavRealDaemonTest(unittest.TestCase):
    def test_signature_limit_and_unsupported_file_are_reported(self):
        with tempfile.TemporaryDirectory(prefix="clamav-test-") as temporary:
            root = pathlib.Path(temporary)
            database = root / "db"
            scan = root / "scan"
            database.mkdir()
            scan.mkdir()
            content = b"harmless clamav test fixture\n"
            (scan / "signature").write_bytes(content)
            digest = hashlib.md5(content, usedforsecurity=False).hexdigest()
            (database / "fixture.hdb").write_text(f"{digest}:{len(content)}:Fixture.Test\n")
            (scan / "oversize").write_bytes(b"\0" * 2048)
            os.mkfifo(scan / "fifo")
            fifo_only = root / "fifo-only"
            fifo_only.mkdir()
            os.mkfifo(fifo_only / "fifo")
            deep_scan = root / "deep-scan"
            deep_file = deep_scan / "a" / "b" / "c" / "signature"
            deep_file.parent.mkdir(parents=True)
            deep_file.write_bytes(content)
            config = root / "clamd.conf"
            socket = root / "clamd.sock"
            config.write_text(
                f"DatabaseDirectory {database}\nLocalSocket {socket}\n"
                "Foreground yes\nAlertExceedsMax yes\nMaxFileSize 1K\nMaxDirectoryRecursion 1\n"
            )
            daemon = subprocess.Popen(
                [shutil.which("clamd"), "--config-file", str(config)],
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            )
            try:
                deadline = time.monotonic() + 15
                while not socket.exists() and daemon.poll() is None and time.monotonic() < deadline:
                    time.sleep(0.05)
                self.assertTrue(socket.exists(), "test clamd did not create its socket")
                result = subprocess.run(
                    [sys.executable, str(WRAPPER), shutil.which("clamdscan"),
                     "--config-file", str(config), "--multiscan", "--fdpass",
                     "--infected", "--allmatch", str(scan)],
                    text=True, capture_output=True, timeout=30, check=False,
                )
                self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertIn("Fixture.Test.UNOFFICIAL FOUND", result.stdout)
                self.assertIn("Heuristics.Limits.Exceeded.MaxFileSize FOUND", result.stdout)
                self.assertIn("Not supported file type", result.stdout)
                self.assertRegex(result.stdout, r"signature findings=1; scan-limit findings=1; warning/error lines=[1-9][0-9]*")

                fifo_result = subprocess.run(
                    [sys.executable, str(WRAPPER), shutil.which("clamdscan"),
                     "--config-file", str(config), "--multiscan", "--fdpass",
                     "--infected", "--allmatch", str(fifo_only)],
                    text=True, capture_output=True, timeout=30, check=False,
                )
                self.assertNotEqual(fifo_result.returncode, 0, fifo_result.stdout + fifo_result.stderr)
                self.assertIn("Not supported file type", fifo_result.stdout)
                self.assertRegex(fifo_result.stdout, r"signature findings=0; scan-limit findings=0; warning/error lines=[1-9][0-9]*")

                deep_result = subprocess.run(
                    [sys.executable, str(WRAPPER), shutil.which("clamdscan"),
                     "--config-file", str(config), "--multiscan", "--fdpass",
                     "--infected", "--allmatch", str(deep_scan)],
                    text=True, capture_output=True, timeout=30, check=False,
                )
                self.assertEqual(deep_result.returncode, 2, deep_result.stdout + deep_result.stderr)
                self.assertIn("cli_realpath: Invalid arguments", deep_result.stdout)
                self.assertNotIn("Fixture.Test.UNOFFICIAL FOUND", deep_result.stdout)
                self.assertRegex(deep_result.stdout, r"signature findings=0; scan-limit findings=0; warning/error lines=[1-9][0-9]*; clamdscan exit=0")
            finally:
                daemon.terminate()
                try:
                    daemon.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    daemon.kill()
                    daemon.wait(timeout=5)


if __name__ == "__main__":
    unittest.main()
