"""Run against disposable, real Git repositories. No GitHub or model test doubles."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "modules/symphony"))
import publish
import submit
import tracker
from identity import APPS
from publish import git, stage


def blocked(action):
    try:
        action()
    except (ValueError, subprocess.CalledProcessError):
        return
    raise AssertionError("unsafe delivery accepted")


def commit(message):
    git("-c", "user.name=Test", "-c", "user.email=test@example.invalid", "commit", "-qm", message)
    return git("rev-parse", "HEAD")


assert APPS["maintainer"][1] == {"metadata": "read", "issues": "read", "pull_requests": "read"}
assert APPS["developer"][1] == {"metadata": "read", "contents": "write", "pull_requests": "write"}
with tempfile.TemporaryDirectory() as temp:
    folder = Path(temp)
    workflow = Path("WORKFLOW.md").read_text(encoding="ascii")
    current = folder / "WORKFLOW.md"
    blocked(lambda: tracker.publish(workflow * 2, folder, "offline"))
    tracker.publish(workflow, folder, "one")
    with current.open() as bound:
        tracker.publish(workflow, folder, "two")
        assert 'token: "one"' in bound.read() and 'token: "two"' in current.read_text()
        assert current.stat().st_mode & 0o777 == 0o640 and list(folder.iterdir()) == [current]

os.environ["SYMPHONY_DRAFT_FILES"] = '["README.org"]'
heading = "\n### 允许自动交付的文件\n\n"
allowed = publish.files_allowed("目标" + heading + "README.org\r\n\r\n### 备注\r\n")
assert allowed == {"README.org"}
for body in ["", "README.org", heading, heading + "*", heading + "../README.org",
             heading + "README.org\nWORKFLOW.md", heading * 2 + "README.org"]:
    blocked(lambda: publish.files_allowed(body))

with tempfile.TemporaryDirectory() as root:
    os.chdir(root)
    origin = Path(root) / "origin"
    git("init", "-q", "-b", "master", str(origin))
    os.chdir(origin)
    Path("README.org").write_text("initial\n")
    git("add", "README.org")
    base = commit("initial")
    worker = Path(root) / "GH-91"
    git("clone", "-q", str(origin), str(worker))
    os.chdir(worker)
    git("switch", "-qc", "codex/gh-91")
    Path(".git/symphony-event").write_text("first\n")
    blocked(lambda: submit.snapshot(2))
    blocked(lambda: submit.snapshot(91))  # no diff
    Path("README.org").write_text("first edit\n")
    req = json.loads(submit.snapshot(91))
    assert req["base"] == base == req["head"] and req["event"] == "first"
    blocked(lambda: submit.snapshot(92))
    Path("extra").symlink_to("README.org")
    blocked(lambda: submit.snapshot(91))
    Path("extra").unlink()
    submit.REQUEST.parent.mkdir()
    submit.REQUEST.write_text("0" * 64)
    blocked(lambda: submit.forward(91))  # stale request must stop before IPC


    def fresh(payload, remote):
        # Each socket activation has a clean clone, including retries.
        clean = tempfile.mkdtemp(dir=root)
        git("clone", "-q", str(origin), clean)
        os.chdir(clean)
        stage(payload, allowed, remote)

    blocked(lambda: fresh(dict(req, base="0"*40), None))
    blocked(lambda: fresh(dict(req, files={"WORKFLOW.md": "edit"}), None))
    fresh(req, None)
    first = commit("first\n\nSymphony-Event: first")
    git("push", "-q", "origin", "HEAD:refs/heads/codex/gh-91")
    assert git("ls-remote", "--refs", "origin", "refs/heads/codex/gh-91").split()[0] == first
    fresh(req, first)  # previous push succeeded, receipt was lost
    blocked(lambda: fresh(dict(req, event="another"), first))
    blocked(lambda: fresh(dict(req, files={"README.org":"different\n"}), first))
    revision = dict(req, head=first, files={"README.org":"second edit\n"})
    blocked(lambda: fresh(revision, first))  # already consumed
    fresh(dict(revision, event="new-owner-event"), first)
    second = commit("second\n\nSymphony-Event: new-owner-event")
    git("push", "-q", "origin", "HEAD:refs/heads/codex/gh-91")
    assert git("rev-parse", second + "^") == first
    blocked(lambda: fresh(req, second))
print("Draft scope, stale requests, Git recovery and append-only revisions passed")
