#!/usr/bin/env python3
"""Wait for an OIDC discovery document without logging provider details."""
import argparse
import http.client
import json
import signal
import sys
import time
import urllib.error
import urllib.parse
import urllib.request


class DiscoveryDeadlineExceeded(Exception):
    pass


def wait_for_discovery(issuer, timeout=60):
    # A socket timeout alone does not bound a response that continually trickles
    # bytes, including while urllib is reading response headers.
    def deadline_expired(signum, frame):
        raise DiscoveryDeadlineExceeded

    if timeout <= 0:
        print(f"OIDC discovery did not become ready within {timeout} seconds; check provider and route health", file=sys.stderr)
        return False
    previous_handler = signal.signal(signal.SIGALRM, deadline_expired)
    previous_timer = signal.setitimer(signal.ITIMER_REAL, timeout)
    started = time.monotonic()
    try:
        try:
            return _wait_for_discovery(issuer, timeout)
        except DiscoveryDeadlineExceeded:
            print(f"OIDC discovery did not become ready within {timeout} seconds; check provider and route health", file=sys.stderr)
            return False
    finally:
        signal.setitimer(signal.ITIMER_REAL, 0)
        signal.signal(signal.SIGALRM, previous_handler)
        if previous_timer[0]:
            signal.setitimer(signal.ITIMER_REAL, max(0.000001, previous_timer[0] - (time.monotonic() - started)), previous_timer[1])


def _wait_for_discovery(issuer, timeout):
    deadline = time.monotonic() + timeout
    delay = 1
    url = issuer.rstrip("/") + "/.well-known/openid-configuration"
    while True:
        try:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                break
            with urllib.request.urlopen(url, timeout=min(3, remaining)) as response:
                document = json.load(response)
            if not isinstance(document, dict) or document.get("issuer") != issuer:
                raise ValueError("issuer mismatch")
            for key in ("authorization_endpoint", "token_endpoint", "jwks_uri"):
                value = document.get(key)
                parsed = urllib.parse.urlparse(value if isinstance(value, str) else "")
                if parsed.scheme != "https" or not parsed.netloc:
                    raise ValueError("invalid endpoint")
            print("OIDC discovery is ready", file=sys.stderr)
            return True
        except urllib.error.HTTPError as error:
            status = error.code
            error.close()
            if status < 500 and status != 429:
                print(f"OIDC discovery configuration error (HTTP {status}); check provider and route configuration", file=sys.stderr)
                return False
        except (ValueError, TypeError):
            print("OIDC discovery configuration error (invalid document); check provider configuration", file=sys.stderr)
            return False
        except (urllib.error.URLError, TimeoutError, OSError, http.client.IncompleteRead):
            pass
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            break
        print("OIDC discovery unavailable; provider or route may still be starting", file=sys.stderr)
        time.sleep(min(delay, remaining))
        delay = min(delay * 2, 8)
    print(f"OIDC discovery did not become ready within {timeout} seconds; check provider and route health", file=sys.stderr)
    return False


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("issuer")
    args = parser.parse_args()
    sys.exit(0 if wait_for_discovery(args.issuer) else 1)
