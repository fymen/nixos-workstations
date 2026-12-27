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
for body in ["", "目标\n## 允许自动交付的文件", heading + "*", heading + "../README.org",
             heading + "README.org\nWORKFLOW.md", heading * 2 + "README.org"]:
    blocked(lambda: publish.files_allowed(body))

font, ui = "system/fonts.nix", "config/waybar.nix"
initial = {font: "{}\n", ui: "{}\n"}
edits = {font: "{ pkgs, ... }: { fonts.packages = [ pkgs.dejavu_fonts ]; }\n",
         ui: "{ programs.waybar.enable = true; }\n"}
blocked(lambda: publish.files_allowed(heading + font))  # narrower installation
os.environ["SYMPHONY_DRAFT_FILES"] = "null"
for body in ["目标", "目标" + heading + "_No response_", "目标" + heading + "\n### 限制"]:
    assert publish.files_allowed(body) is None
scope = publish.files_allowed(heading + font + "\n" + ui)
assert scope == set(initial)
protected = ["flake.nix", ".github/workflows/ci.yml", "checks/hosts.nix", "scripts/foo.nix",
             "modules/symphony/default.nix", "system/agent-identities.nix", "hosts/laptop/secrets/default.nix",
             "hosts/desktop/configuration.nix", "config/gnupg.nix", "config/../flake.nix"]
for path in protected:
    blocked(lambda: publish.files_allowed(heading + path))

with tempfile.TemporaryDirectory() as root:
    os.chdir(root)
    origin = Path(root) / "origin"
    git("init", "-q", "-b", "master", str(origin))
    os.chdir(origin)
    Path("README.org").write_text("initial\n")
    for path, text in initial.items():
        Path(path).parent.mkdir(parents=True)
        Path(path).write_text(text)
    git("add", "README.org", *initial)
    base = commit("initial")
    worker = Path(root) / "GH-91"
    git("clone", "-q", str(origin), str(worker))
    os.chdir(worker)
    git("switch", "-qc", "codex/gh-91")
    Path(".git/symphony-event").write_text("first\n")
    blocked(lambda: submit.snapshot(2))
    blocked(lambda: submit.snapshot(91))  # no diff

    def fresh(payload, remote, permitted=allowed):
        # Each socket activation has a clean clone, including retries.
        clean = tempfile.mkdtemp(dir=root)
        git("clone", "-q", str(origin), clean)
        os.chdir(clean)
        stage(payload, permitted, remote)

    for name, value in edits.items():
        Path(name).write_text(value)
    config = json.loads(submit.snapshot(91))
    assert config["files"] == edits
    fresh(config, None, None)  # no optional file list
    assert set(git("diff", "--cached", "--name-only").splitlines()) == scope
    fresh(config, None, scope)
    blocked(lambda: fresh(config, None, {ui}))
    blocked(lambda: fresh(dict(config, files={"README.org": "extra\n"}), None, None))
    for path in protected:
        blocked(lambda: fresh(dict(config, files={path: "{}\n"}), None, None))

    os.chdir(worker)
    Path(ui).chmod(0o755)
    blocked(lambda: submit.snapshot(91))
    Path(ui).unlink()
    Path(ui).symlink_to("../README.org")
    blocked(lambda: submit.snapshot(91))
    git("restore", "--", *initial)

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

    # A revision must validate the whole PR, including files inherited from its head.
    for case in ("valid", "protected", "executable", "symlink"):
        os.chdir(origin)
        git("switch", "-qc", case, base)
        target = Path(ui)
        if case == "valid":
            target.write_text(edits[ui])
        elif case == "protected":
            target = Path("flake.nix")
            target.write_text("{}\n")
        elif case == "executable":
            target.chmod(0o755)
        else:
            target.unlink()
            target.symlink_to("../README.org")
        git("add", str(target))
        head = commit(case)
        git("switch", "-q", "master")
        update = dict(config, head=head, files={font: edits[font]})
        if case == "valid":
            fresh(update, head, None)
            blocked(lambda: fresh(update, head, {font}))
        else:
            blocked(lambda: fresh(update, head, None))
print("Configuration scope, stale requests, Git recovery and append-only revisions passed")
