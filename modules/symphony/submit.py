"""Request delivery from the current Symphony checkout. Never handle App credentials."""
import hashlib
import json
from pathlib import Path
import re
import socket
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from scope import public_workpad, validate

REQUEST = Path(".local/delivery.request")
LIMIT = 256 * 1024


def need(ok):
    if not ok:
        raise ValueError("invalid or stale delivery request")


def git(*args):
    return subprocess.check_output(["git", "--no-optional-locks", "-c", "core.fsmonitor=false", *args])


def snapshot(number):
    need(number > 0 and number != 2 and git("branch", "--show-current").strip() == f"codex/gh-{number}".encode())
    git("diff", "--cached", "--exit-code", "--quiet")
    git("diff", "--check")
    names = git("ls-files", "-z", "--modified", "--others", "--exclude-standard")
    names = set(names.decode().split("\0")) - {""}
    validate("origin/master", names)
    kind = Path(".git/symphony-mode").read_text().strip()
    body = dict(number=number, kind=kind, event=Path(".git/symphony-event").read_text().strip(),
                base=git("rev-parse", "origin/master").decode().strip(),
                head=git("rev-parse", "HEAD").decode().strip())
    if kind == "workpad":
        path = Path(".local/workpad.md")
        need(not names and body["base"] == body["head"] and path.is_file()
             and path.resolve() == Path.cwd()/path and path.stat().st_nlink == 1
             and path.stat().st_size <= 12 * 1024)
        body["text"] = path.read_bytes().decode()
        public_workpad(body["text"])
    else:
        need(kind == "draft" and names)
        body["files"] = {name: Path(name).read_bytes().decode() for name in sorted(names)}
    data = json.dumps(body, sort_keys=True).encode()
    need(len(data) <= LIMIT)
    return data


def request(kind):
    match = re.fullmatch(r"GH-([1-9][0-9]*)", Path.cwd().name)
    need(match and not REQUEST.parent.is_symlink() and not REQUEST.exists())
    data = snapshot(int(match[1]))
    need(json.loads(data)["kind"] == kind)
    if kind == "draft":
        subprocess.run(["make", "ci"], check=True)
        subprocess.run(["make", "-s", "impact", "FORMAT=json", "IMPACT_BASE=origin/master"], check=True)
        need(snapshot(int(match[1])) == data)
    REQUEST.parent.mkdir(exist_ok=True)
    with REQUEST.open("x") as f:
        f.write(hashlib.sha256(data).hexdigest())
    print("Delivery requested. Check the delivery receipt for confirmation.")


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
    req = json.loads(data)
    kind = req["kind"]
    need(receipt["event"] == req["event"] and receipt["draft"] is (kind == "draft"))
    if kind == "workpad":
        need(receipt["sha256"] == hashlib.sha256(req["text"].encode()).hexdigest())
    with Path(f".local/{kind}.receipt").open("x") as f:
        json.dump(receipt, f)
    print(receipt["url"])


if __name__ == "__main__":
    if sys.argv[1:] in (["--draft"], ["--workpad"]):
        request(sys.argv[1][2:])
    elif len(sys.argv) == 3 and sys.argv[1] == "--forward":
        forward(int(sys.argv[2]))
    else:
        sys.exit("Usage: workstation-submit --draft | --workpad")
