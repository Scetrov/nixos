import contextlib
import http.server
import importlib.util
import io
import json
import pathlib
import socketserver
import threading
import time
import unittest
import urllib.error
from unittest import mock


PATH = pathlib.Path(__file__).resolve().parents[2] / "src/roles/nixos/files/etc/nixos/modules/oidc-readiness.py"
spec = importlib.util.spec_from_file_location("oidc_readiness", PATH)
readiness = importlib.util.module_from_spec(spec)
spec.loader.exec_module(readiness)
ISSUER = "https://identity.example/application/o/test/"
DOCUMENT = {"issuer": ISSUER, "authorization_endpoint": "https://identity.example/authorize", "token_endpoint": "https://identity.example/token", "jwks_uri": "https://identity.example/keys"}


def response(document):
    return contextlib.closing(io.BytesIO(json.dumps(document).encode()))


class ReadinessTests(unittest.TestCase):
    def test_transient_failure_then_ready(self):
        with mock.patch.object(readiness.urllib.request, "urlopen", side_effect=[urllib.error.URLError("sensitive URL"), response(DOCUMENT)]) as request, mock.patch.object(readiness.time, "sleep") as sleep, contextlib.redirect_stderr(io.StringIO()) as log:
            self.assertTrue(readiness.wait_for_discovery(ISSUER))
        self.assertEqual(request.call_count, 2)
        sleep.assert_called_once_with(1)
        self.assertNotIn("sensitive URL", log.getvalue())

    def test_http_503_is_retryable(self):
        error = urllib.error.HTTPError("secret", 503, "secret", {}, None)
        with mock.patch.object(readiness.urllib.request, "urlopen", side_effect=[error, response(DOCUMENT)]), mock.patch.object(readiness.time, "sleep") as sleep, contextlib.redirect_stderr(io.StringIO()) as log:
            self.assertTrue(readiness.wait_for_discovery(ISSUER))
        sleep.assert_called_once_with(1)
        self.assertNotIn("secret", log.getvalue())

    def test_incomplete_response_retries_without_logging_body(self):
        class Handler(http.server.BaseHTTPRequestHandler):
            attempts = 0

            def do_GET(self):
                type(self).attempts += 1
                issuer = f"http://127.0.0.1:{self.server.server_port}/application/o/test/"
                body = json.dumps({**DOCUMENT, "issuer": issuer}).encode()
                self.send_response(200)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(b"secret" if self.attempts == 1 else body)

            def log_message(self, *args):
                pass

        server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            url = f"http://127.0.0.1:{server.server_port}"
            with mock.patch.object(readiness.time, "sleep"), contextlib.redirect_stderr(io.StringIO()) as log:
                self.assertTrue(readiness.wait_for_discovery(ISSUER.replace("https://identity.example", url)))
        finally:
            server.shutdown()
            server.server_close()
            thread.join()
        self.assertEqual(Handler.attempts, 2)
        self.assertNotIn("secret", log.getvalue())

    def test_trickling_response_obeys_wall_clock_deadline(self):
        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                self.send_response(200)
                self.send_header("Content-Length", "10000")
                self.end_headers()
                try:
                    for _ in range(100):
                        self.wfile.write(b"x")
                        self.wfile.flush()
                        time.sleep(0.03)
                except (BrokenPipeError, ConnectionResetError):
                    pass

            def log_message(self, *args):
                pass

        server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            start = time.monotonic()
            with contextlib.redirect_stderr(io.StringIO()) as log:
                self.assertFalse(readiness.wait_for_discovery(f"http://127.0.0.1:{server.server_port}/secret", timeout=0.3))
            elapsed = time.monotonic() - start
        finally:
            server.shutdown()
            server.server_close()
            thread.join()
        self.assertLess(elapsed, 1.0)
        self.assertIn("did not become ready", log.getvalue())
        self.assertNotIn("secret", log.getvalue())

    def test_trickling_headers_obey_wall_clock_deadline(self):
        class Handler(socketserver.BaseRequestHandler):
            def handle(self):
                self.request.recv(4096)
                try:
                    self.request.sendall(b"HTTP/1.1 200 OK\r\nX-Slow: ")
                    for _ in range(100):
                        self.request.sendall(b"x")
                        time.sleep(0.03)
                except (BrokenPipeError, ConnectionResetError):
                    pass

        server = socketserver.TCPServer(("127.0.0.1", 0), Handler)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            start = time.monotonic()
            with contextlib.redirect_stderr(io.StringIO()) as log:
                self.assertFalse(readiness.wait_for_discovery(f"http://127.0.0.1:{server.server_address[1]}/secret", timeout=0.3))
            elapsed = time.monotonic() - start
        finally:
            server.shutdown()
            server.server_close()
            thread.join()
        self.assertLess(elapsed, 1.0)
        self.assertIn("did not become ready", log.getvalue())
        self.assertNotIn("secret", log.getvalue())

    def test_timeout_fails_closed(self):
        clock = [0]
        def sleep(seconds):
            clock[0] += seconds
        with mock.patch.object(readiness.urllib.request, "urlopen", side_effect=urllib.error.URLError("secret")), mock.patch.object(readiness.time, "monotonic", side_effect=lambda: clock[0]), mock.patch.object(readiness.time, "sleep", side_effect=sleep), contextlib.redirect_stderr(io.StringIO()) as log:
            self.assertFalse(readiness.wait_for_discovery(ISSUER, timeout=10))
        self.assertEqual(clock[0], 10)
        self.assertNotIn("secret", log.getvalue())

    def test_invalid_document_and_http_404_fail_immediately(self):
        for result in (response({**DOCUMENT, "issuer": "wrong"}), urllib.error.HTTPError("secret", 404, "secret", {}, None)):
            with self.subTest(result=type(result)), mock.patch.object(readiness.urllib.request, "urlopen", side_effect=[result] if isinstance(result, Exception) else None, return_value=result), mock.patch.object(readiness.time, "sleep") as sleep, contextlib.redirect_stderr(io.StringIO()) as log:
                self.assertFalse(readiness.wait_for_discovery(ISSUER))
                sleep.assert_not_called()
                self.assertNotIn("secret", log.getvalue())

    def test_rate_limit_retries_with_capped_backoff(self):
        errors = [urllib.error.HTTPError("secret", 429, "secret", {}, None) for _ in range(5)]
        with mock.patch.object(readiness.urllib.request, "urlopen", side_effect=errors + [response(DOCUMENT)]) as request, mock.patch.object(readiness.time, "sleep") as sleep, contextlib.redirect_stderr(io.StringIO()) as log:
            self.assertTrue(readiness.wait_for_discovery(ISSUER))
        self.assertEqual(sleep.call_args_list, [mock.call(n) for n in (1, 2, 4, 8, 8)])
        self.assertEqual(request.call_args_list[0].args[0], ISSUER.rstrip("/") + "/.well-known/openid-configuration")
        self.assertNotIn("secret", log.getvalue())

    def test_invalid_required_endpoints_fail_without_retry(self):
        for key in ("authorization_endpoint", "token_endpoint", "jwks_uri"):
            for value in (None, "http://identity.example/path", "https:///missing-host", 123):
                with self.subTest(key=key, value=value), mock.patch.object(readiness.urllib.request, "urlopen", return_value=response({**DOCUMENT, key: value})), mock.patch.object(readiness.time, "sleep") as sleep, contextlib.redirect_stderr(io.StringIO()) as log:
                    self.assertFalse(readiness.wait_for_discovery(ISSUER))
                    sleep.assert_not_called()
                    self.assertIn("invalid document", log.getvalue())

    def test_both_services_gate_their_start(self):
        modules = PATH.parent
        forgejo = (modules / "forgejo.nix").read_text()
        browser = (modules / "filebrowser.nix").read_text()
        self.assertLess(forgejo.index("${./oidc-readiness.py}"), forgejo.index("${./forgejo-reconcile.py}"))
        self.assertIn("application/o/forgejo/", forgejo)
        self.assertIn("application/o/filebrowser/", browser)
        self.assertIn("${./oidc-readiness.py}", browser)


if __name__ == "__main__":
    unittest.main()
