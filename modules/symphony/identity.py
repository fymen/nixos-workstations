"""Narrow, repository-scoped installation grants. Each unit receives only its own key."""
import base64
from contextlib import contextmanager
from datetime import datetime
import json
import os
from pathlib import Path
import subprocess
import time

REPO = "fymen/nixos-workstations"
API = "/repos/" + REPO
APPS = {
    "maintainer": (6397827, dict(metadata="read", issues="read", pull_requests="read")),
    "developer": (6397806, dict(metadata="read", contents="write", pull_requests="write")),
}


def need(ok, step):
    if not ok:
        raise ValueError(step)


def run(*cmd, data=b"", **extra):
    return subprocess.run(cmd, input=data, env={**os.environ, **extra}, capture_output=True,
                          check=True, timeout=120).stdout.decode().strip()


def api(token, path, body=None, method="GET"):
    # Only fixed GitHub endpoints. Keep authorization off argv and out of logs.
    cmd = ["curl", "-qfsS", "--max-time", "25", "-X", method, "-H", "@-"]
    if body is not None:
        cmd += ["--json", json.dumps(body)]
    raw = run(*cmd, "https://api.github.com" + path, data=f"Authorization: Bearer {token}\n".encode())
    return json.loads(raw) if raw else None


@contextmanager
def installation(role):
    app_id, rights = APPS[role]
    key = Path(os.environ["CREDENTIALS_DIRECTORY"]) / ("symphony-" + role)
    need(os.getuid() != 0 and key.is_file(), "credential")

    def enc(data):
        return base64.urlsafe_b64encode(data).rstrip(b"=")
    now = int(time.time())
    claims = json.dumps(dict(iat=now-60, exp=now+300, iss=str(app_id))).encode()
    msg = enc(b'{"alg":"RS256","typ":"JWT"}') + b"." + enc(claims)
    sig = subprocess.run(["openssl", "dgst", "-sha256", "-sign", str(key)], input=msg,
                         capture_output=True, check=True, timeout=10).stdout
    jwt = (msg + b"." + enc(sig)).decode()
    app = api(jwt, "/app")
    need(app["id"] == app_id and app["slug"] == "fymen-symphony-" + role
         and app["owner"]["id"] == 15723862, "identity")
    inst = api(jwt, API + "/installation")
    need(inst["app_id"] == app_id and inst["account"]["id"] == 15723862 and not inst.get("suspended_at")
         and type(inst["id"]) is int, "installation")
    grant = api(jwt, f"/app/installations/{inst['id']}/access_tokens",
                dict(repository_ids=[1511535466], permissions=rights), "POST")
    token = grant["token"]
    try:
        remaining = datetime.fromisoformat(grant["expires_at"].replace("Z", "+00:00")).timestamp() - time.time()
        need(3300 <= remaining <= 3700 and grant["permissions"] == rights, "scope or lifetime")
        page = api(token, "/installation/repositories?per_page=100")
        repo, = page["repositories"]
        need(page["total_count"] == 1 and repo["id"] == 1511535466 and repo["owner"]["id"] == 15723862
             and repo["full_name"] == REPO and not repo["private"] and repo["default_branch"] == "master", "repository")
        yield token
    finally:
        api(token, "/installation/token", method="DELETE")
