"""Request a draft from the current Symphony checkout. Never handle App credentials."""
import hashlib
import json
from pathlib import Path
import re
import socket
import subprocess
import sys

REQUEST = Path(".local/draft.request")
LIMIT = 256 * 1024


def need(ok):
    if not ok:
        raise ValueError("invalid or stale draft request")


def git(*args):
    return subprocess.check_output(["git", "--no-optional-locks", "-c", "core.fsmonitor=false", *args])


def snapshot(number):
    need(number > 0 and number != 2 and git("branch", "--show-current").strip() == f"codex/gh-{number}".encode())
    git("diff", "--cached", "--exit-code", "--quiet")
    git("diff", "--check")
    names = git("ls-files", "-z", "--modified", "--others", "--exclude-standard")
    files = {}
    for name in sorted(set(names.decode().split("\0")) - {""}):
        path = Path(name)
        need(path.resolve() == Path.cwd() / name and path.is_file() and path.stat().st_size <= LIMIT)
        files[name] = path.read_bytes().decode()
    need(bool(files))
    body = dict(number=number, event=Path(".git/symphony-event").read_text().strip(),
                base=git("rev-parse", "origin/master").decode().strip(),
                head=git("rev-parse", "HEAD").decode().strip(), files=files)
    data = json.dumps(body, sort_keys=True).encode()
    need(len(data) <= LIMIT)
    return data


def request():
    match = re.fullmatch(r"GH-([1-9][0-9]*)", Path.cwd().name)
    need(match and not REQUEST.exists())
    data = snapshot(int(match[1]))
    subprocess.run(["make", "ci"], check=True)
    impact = subprocess.check_output(["make", "-s", "impact", "FORMAT=json"])
    for host in json.loads(impact)["affected"]:
        subprocess.run(["make", "verify", "HOST=" + host], check=True)
    need(snapshot(int(match[1])) == data)
    REQUEST.parent.mkdir(exist_ok=True)
    with REQUEST.open("x") as f:
        f.write(hashlib.sha256(data).hexdigest())
    print("Draft requested. Check the delivery receipt for confirmation.")


def forward(number):
    # Called by the installed hook after the checkout has been saved.
    need(not REQUEST.parent.is_symlink() and not REQUEST.is_symlink() and REQUEST.stat().st_size == 64)
    data = snapshot(number)
    need(REQUEST.read_text() == hashlib.sha256(data).hexdigest())
    with socket.socket(socket.AF_UNIX) as peer:
        peer.settimeout(540)
        peer.connect("/run/ws-symphony-draft.sock")
        peer.sendall(data)
        peer.shutdown(socket.SHUT_WR)
        receipt = json.loads(peer.makefile("rb").read(1024))
    need(receipt["event"] == json.loads(data)["event"] and receipt["draft"] is True)
    with Path(".local/draft.receipt").open("x") as f:
        json.dump(receipt, f)
    print(receipt["url"])


if __name__ == "__main__":
    if sys.argv[1:] == ["--draft"]:
        request()
    elif len(sys.argv) == 3 and sys.argv[1] == "--forward":
        forward(int(sys.argv[2]))
    else:
        sys.exit("Usage: workstation-submit --draft")
