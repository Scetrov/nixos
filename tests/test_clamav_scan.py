import pathlib
import subprocess
import sys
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


if __name__ == "__main__":
    unittest.main()
