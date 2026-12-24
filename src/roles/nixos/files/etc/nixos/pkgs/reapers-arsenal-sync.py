"""One-way, fast-forward-only publication of the assessed Git branch."""

import base64
import datetime as dt
import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path
from urllib.error import URLError
from urllib.request import HTTPRedirectHandler, Request, build_opener

import jwt
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa

SOURCE = "Scetrov/reapers-arsenal"
SOURCE_ID = 1398729767
DESTINATION = "frontier-reapers/reapers-arsenal"
MAIN = "refs/heads/main"
BASELINE = "569dbdd7abd4a5f246f413693a7aecb98b6aaa9f"
CHECKPOINT = "refs/sync/published"


class Blocked(Exception):
    pass


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


def github(role, endpoint, bearer, payload=None):
    request = Request(f"https://api.github.com{endpoint}", headers={
        "Authorization": f"Bearer {bearer}",
        "Content-Type": "application/json",
        "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28",
        "User-Agent": "habiki-reapers-arsenal-sync",
    }, data=json.dumps(payload).encode() if payload is not None else None)
    try:
        with build_opener(NoRedirect).open(request, timeout=20) as response:
            data = response.read(131073)
            if response.status != (201 if payload is not None else 200) or len(data) > 131072:
                raise Blocked(f"unexpected GitHub {role} response")
            result = json.loads(data)
            if not isinstance(result, dict):
                raise Blocked(f"invalid GitHub {role} response")
            return result
    except (URLError, ValueError, TimeoutError) as error:
        status = getattr(error, "code", "unavailable")
        raise Blocked(f"GitHub {role} safety check failed ({status})") from None


def installation_token(role, app_id, private_key, name, repository_id, permissions):
    try:
        key = serialization.load_pem_private_key(private_key, password=None)
    except (ValueError, TypeError):
        raise Blocked(f"invalid {role} App private key") from None
    if not isinstance(key, rsa.RSAPrivateKey) or key.key_size < 2048:
        raise Blocked(f"invalid {role} App private key")
    now = int(time.time())
    proof = jwt.encode({"iat": now - 60, "exp": now + 540, "iss": str(app_id)}, key, algorithm="RS256")
    installation = github(role, f"/repos/{name}/installation", proof)
    installation_id = installation.get("id")
    if (type(installation_id) is not int or installation_id <= 0
            or installation.get("app_id") != app_id or installation.get("suspended_at") is not None):
        raise Blocked(f"unexpected or suspended {role} App installation")
    result = github(role, f"/app/installations/{installation_id}/access_tokens", proof, {
        "repository_ids": [repository_id], "permissions": permissions,
    })
    expected = {"metadata": "read", **permissions}
    actual = result.get("permissions")
    if (not isinstance(actual, dict) or any(actual.get(k) != v for k, v in permissions.items())
            or any(expected.get(k) != v and v != "none" for k, v in actual.items())):
        raise Blocked(f"unexpected {role} installation token permissions")
    repositories = result.get("repositories")
    if repositories is not None and (
        not isinstance(repositories, list) or len(repositories) != 1
        or not isinstance(repositories[0], dict) or repositories[0].get("id") != repository_id
    ):
        raise Blocked(f"unexpected {role} installation token repository scope")
    try:
        expires = dt.datetime.strptime(result["expires_at"], "%Y-%m-%dT%H:%M:%SZ").replace(
            tzinfo=dt.timezone.utc).timestamp()
    except (KeyError, TypeError, ValueError):
        raise Blocked(f"invalid {role} installation token expiry") from None
    token = result.get("token")
    if not isinstance(token, str) or not re.fullmatch(r"[a-zA-Z0-9_.-]+", token) or not 600 < expires - now <= 3900:
        raise Blocked(f"invalid or expiring {role} installation token")
    return token


def require_repository(role, name, repository_id, bearer):
    metadata = github(role, f"/repos/{name}", bearer)
    if (metadata.get("full_name"), metadata.get("id"), metadata.get("visibility")) != (
        name, repository_id, "private"
    ) or metadata.get("fork") is not False:
        raise Blocked(f"{role} is not the approved independent private repository")


class Sync:
    def __init__(self, repo, scanner_config, app_ids):
        self.repo = repo
        self.scanner_config = scanner_config
        self.app_ids = app_ids
        self.tokens = {}
        self.env = {
            **{key: value for key, value in os.environ.items() if not key.startswith("GIT_")},
            "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_CONFIG_GLOBAL": "/dev/null",
            "GIT_CONFIG_COUNT": "0",
            "GIT_NO_REPLACE_OBJECTS": "1",
            "GIT_TERMINAL_PROMPT": "0",
            "GIT_LFS_SKIP_PUSH": "1",
        }

    def authorize(self, role, name, repository_id, permissions):
        key = (Path(os.environ["CREDENTIALS_DIRECTORY"]) / f"{role}.pem").read_bytes()
        self.tokens[role] = installation_token(role, self.app_ids[role], key, name, repository_id, permissions)
        require_repository(role, name, repository_id, self.tokens[role])

    def git(self, *args, role=None, accepted=(0,)):
        env = dict(self.env)
        if role:
            # Keep credentials out of argv, remote URLs and persistent Git config.
            basic = base64.b64encode(f"x-access-token:{self.tokens[role]}".encode()).decode()
            env.update(GIT_ALLOW_PROTOCOL="https", GIT_CONFIG_COUNT="1",
                       GIT_CONFIG_KEY_0="http.https://github.com/.extraHeader",
                       GIT_CONFIG_VALUE_0=f"Authorization: Basic {basic}")
        result = subprocess.run([
            "git", "-c", "core.hooksPath=/dev/null", "-c", "credential.helper=",
            "-c", "http.followRedirects=false",
            "-C", self.repo, *args,
        ], env=env, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        if result.returncode not in accepted:
            raise Blocked(f"Git {args[0]} failed ({role or 'local'}, exit {result.returncode})")
        return result

    def ref(self, rev):
        result = self.git("rev-parse", "--verify", "--quiet", f"{rev}^{{commit}}", accepted=(0, 1))
        return result.stdout.decode().strip() if result.returncode == 0 else None

    def ancestor(self, older, newer):
        return self.git("merge-base", "--is-ancestor", older, newer, accepted=(0, 1)).returncode == 0

    def remote(self, role):
        return f"https://github.com/{SOURCE if role == 'source' else DESTINATION}.git"

    def fetch(self, role):
        self.git("fetch", "--no-tags", "--no-recurse-submodules", self.remote(role), MAIN, role=role)
        return self.ref("FETCH_HEAD")

    def destination_head(self):
        result = self.git("ls-remote", "--exit-code", "--refs", self.remote("destination"), MAIN,
                          role="destination", accepted=(0, 2))
        if result.returncode == 2:
            return None
        match = re.fullmatch(rb"([0-9a-f]{40})\trefs/heads/main\n", result.stdout)
        if not match:
            raise Blocked("unexpected destination main response")
        return match[1].decode()

    def scan(self, older, newer):
        if older == newer:
            return
        options = ["gitleaks", "--config", self.scanner_config, "--gitleaks-ignore-path", "/dev/null",
                   "--ignore-gitleaks-allow", "--redact=100", "--exit-code=42", "--no-banner"]
        revs = f"{older}..{newer}"
        # Include merge resolutions and scan commit messages separately from file diffs.
        messages = self.git("log", "--format=%B", revs).stdout
        for args, content in (
            (["git", "--log-opts", f"--diff-merges=first-parent {revs}", "."], None),
            (["stdin"], messages),
        ):
            result = subprocess.run(options + args, cwd=self.repo, env=self.env, input=content,
                                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            if result.returncode:
                raise Blocked("Gitleaks found potential secrets" if result.returncode == 42
                              else f"Gitleaks failed (exit {result.returncode})")

    def run(self, destination_id):
        if not self.repo.exists():
            self.repo.mkdir()
        if not (self.repo / "HEAD").exists():
            self.git("init", "--bare", "--template=", "--initial-branch=main")
        self.authorize("source", SOURCE, SOURCE_ID, {"contents": "read"})
        candidate = self.fetch("source")
        published = self.ref(CHECKPOINT)
        if not candidate or not self.ref(BASELINE) or not self.ancestor(BASELINE, candidate):
            raise Blocked("source main does not descend from the assessed commit")
        if published and not self.ancestor(published, candidate):
            raise Blocked("source main rewound or diverged from the last publication")
        self.scan(published or BASELINE, candidate)

        self.authorize("destination", DESTINATION, destination_id,
                       {"contents": "write", "workflows": "write", "administration": "read"})
        actions = github("destination", f"/repos/{DESTINATION}/actions/permissions", self.tokens["destination"])
        if actions.get("enabled") is not False:
            raise Blocked("destination Actions must be disabled")
        current = self.destination_head()
        if current and not self.ref(current) and self.fetch("destination") != current:
            raise Blocked("destination main changed while checking ancestry")
        if current and not self.ancestor(current, candidate):
            raise Blocked("destination main diverged; no push performed")
        if published and (not current or not self.ancestor(published, current)):
            raise Blocked("destination main disappeared or rewound; no push performed")
        if current != candidate:
            # Git's non-force update also rejects a concurrent divergent push.
            self.git("push", "--no-follow-tags", "--recurse-submodules=no",
                     self.remote("destination"), f"{candidate}:{MAIN}", role="destination")
        if self.destination_head() != candidate:
            raise Blocked("could not verify destination main after sync")
        self.git("update-ref", CHECKPOINT, candidate)
        print(f"reapers-arsenal-sync: {'published' if current != candidate else 'verified'} main {candidate}")


def main():
    try:
        state = Path(os.environ["STATE_DIRECTORY"])
        app_ids = {"source": int(sys.argv[3]), "destination": int(sys.argv[4])}
        if min(app_ids.values()) <= 0 or app_ids["source"] == app_ids["destination"]:
            raise Blocked("two distinct App IDs are required")
        Sync(state / "git", sys.argv[1], app_ids).run(int(sys.argv[2]))
        return 0
    except (Blocked, OSError, ValueError, TypeError, AttributeError, KeyError, IndexError, jwt.PyJWTError) as error:
        # Raw server/tool errors can include credential or repository contents.
        message = str(error) if isinstance(error, Blocked) else type(error).__name__
        print(f"reapers-arsenal-sync: blocked: {message}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
