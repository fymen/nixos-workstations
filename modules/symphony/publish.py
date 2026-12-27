"""One systemd socket request, one Workpad or one workstation draft."""
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from scope import check_paths, public_workpad, validate
from identity import API, REPO, api, installation, need, run

BOT = "fymen-workstation-developer[bot]"
BOT_ID = 374273994
LIMIT = 256 * 1024


def workpad(req, token, authorize):
    text, n = req["text"], req["number"]
    need(req["head"] == req["base"], "research baseline")
    public_workpad(text)
    run("gitleaks", "stdin", "--redact=100", "--no-banner", "--ignore-gitleaks-allow", data=text.encode())
    issue = API + f"/issues/{n}"
    pin = Path(os.environ["STATE_DIRECTORY"]) / str(n)

    def lookup():
        info = api(token, issue)
        need("pull_request" not in info and info["number"] == n, "ordinary issue")
        total = info["comments"]
        need(0 <= total <= 1000, "comment count")
        rows = [row for page in range(1, max(1, (total + 99)//100) + 1)
                for row in api(token, issue + f"/comments?per_page=100&page={page}")]
        need(len({row["id"] for row in rows}) == len(rows) == total, "incomplete comments")
        own = [row for row in rows if row["user"]["id"] == BOT_ID]
        if not own:
            return None
        row, = own
        need(row["user"]["login"] == BOT and row["issue_url"] == "https://api.github.com" + issue
             and row["html_url"] == f"https://github.com/{REPO}/issues/{n}#issuecomment-{row['id']}"
             and row["body"].startswith("## Codex Workpad\n"), "comment identity")
        return row

    row = lookup()
    if pin.exists():
        need(row and pin.read_text() in ("", str(row["id"])), "missing or replaced workpad")
    authorize()
    try:
        if row is None:
            # Never blindly POST again if the response is lost.
            pin.touch(mode=0o600, exist_ok=False)
            row = api(token, issue + "/comments", dict(body=text), "POST")
        elif row["body"] != text:
            api(token, API + f"/issues/comments/{row['id']}", dict(body=text), "PATCH")
    except (subprocess.SubprocessError, json.JSONDecodeError):
        pass  # Only the independent readback below can confirm the write.
    saved = lookup()
    need(saved and (row is None or saved["id"] == row["id"]) and saved["body"] == text,
         "workpad readback")
    pin.write_text(str(saved["id"]))
    return dict(event=req["event"], draft=False, comment=saved["id"], url=saved["html_url"],
                sha256=hashlib.sha256(text.encode()).hexdigest())


def git(*args, **env):
    return run("git", "-c", "core.hooksPath=/dev/null", *args, **env)


def stage(req, allowed, remote):
    # Rebuild the diff on a fresh checkout. Only Git reads and writes its metadata.
    base, head, files = req["base"], req["head"], req["files"]
    need(git("rev-parse", "origin/master") == base, "master moved")
    git("merge-base", "--is-ancestor", base, head)
    git("switch", "-q", "--detach", head)
    need(files and isinstance(files, dict), "empty request")
    check_paths(files, allowed)
    previous = validate(base, allowed=allowed)
    need(allowed is not None or "README.org" not in previous | files.keys(), "list README explicitly")
    for name, content in files.items():
        target = Path(name)
        need(target.resolve().is_relative_to(Path.cwd()) and target.resolve() == Path.cwd()/name
             and not target.is_symlink() and "\0" not in content, "unsafe file")
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(content.encode())
    git("add", "--", *files)
    git("diff", "--cached", "--check", base)
    changed = validate(base, files, allowed)
    need(changed and git("diff", "--cached", "--name-only"), "empty or foreign diff")
    if remote == head:
        need(git("log", "-1", "--format=%(trailers:key=Symphony-Event,valueonly)", head) != req["event"],
             "event already published")
    if remote and remote != head:
        # An earlier push may have succeeded before the receipt was saved.
        need(git("rev-parse", remote + "^") == head and
             git("log", "-1", "--format=%(trailers:key=Symphony-Event,valueonly)", remote) == req["event"], "head moved")
        git("diff", "--cached", "--exit-code", "--quiet", remote)


def deliver(req, token):
    number, base, head, event = (req[k] for k in ("number", "base", "head", "event"))
    branch = f"codex/gh-{number}"
    pulls = API + f"/pulls?state=all&head=fymen%3Acodex%2Fgh-{number}&per_page=100"

    def authorized():
        current = json.loads(run("bash", os.environ["SYMPHONY_HOOK"], "scope", str(number), GITHUB_TOKEN=token))
        master = api(token, API + "/branches/master")
        need(current["event"] == event and master["protected"] and master["commit"]["sha"] == base, "stale task")
        need(req["kind"] == current["kind"], "delivery mode")
        return current["files"]

    if req["kind"] == "workpad":
        authorized()
        return workpad(req, token, authorized)

    def existing(sha):
        rows = api(token, pulls)
        if not rows:
            return None
        pr, = rows
        need(pr["state"] == "open" and pr["draft"] and pr["user"]["id"] == BOT_ID and
             pr["head"]["repo"]["id"] == 1511535466 and pr["head"]["ref"] == branch and
             pr["head"]["sha"] == sha and pr["base"]["ref"] == "master" and pr["base"]["sha"] == base
             and not pr.get("auto_merge"), "not the unique Developer draft")
        return pr["number"]

    def remote_head():
        row = git("ls-remote", "--refs", "origin", "refs/heads/" + branch)
        return row.split()[0] if row else None

    allowed = authorized()
    git("clone", "-q", "--no-tags", "--branch", "master", "https://github.com/" + REPO + ".git", ".")
    remote = remote_head()
    draft = existing(remote)
    need((remote or head == base) and (draft or head == base and remote != base), "unexpected branch")
    stage(req, allowed, remote)
    run("sha256sum", "--quiet", "-c", os.environ["SYMPHONY_POLICY"])
    run(os.environ["SYMPHONY_VERIFY"])
    need(authorized() == allowed and existing(remote) == draft and remote_head() == remote, "changed during checks")
    sha = remote
    if not remote or remote == head:
        git("-c", "user.name=" + BOT, "-c", f"user.email={BOT_ID}+{BOT}@users.noreply.github.com",
            "commit", "-qm", f"Workstation request #{number}", "-m", f"Symphony-Event: {event}\nAgent-Deployment: disabled")
        sha = git("rev-parse", "HEAD")
        header = base64.b64encode(("x-access-token:" + token).encode()).decode()
        git("--config-env=http.https://github.com/.extraHeader=GIT_AUTH", "push", "origin",
            "HEAD:refs/heads/" + branch, GIT_AUTH="Authorization: Basic " + header)
    need(remote_head() == sha and authorized() == allowed and existing(sha) == draft, "push readback")
    if not draft:
        result = api(token, API + "/pulls", dict(head=branch, base="master", draft=True, maintainer_can_modify=False,
                     title=f"Workstation request #{number}", body=f"Refs #{number}\n\nAgent-Deployment: disabled"), "POST")
        draft = result["number"]
    need(existing(sha) == draft, "draft readback")
    return dict(event=event, draft=True, sha=sha, url=f"https://github.com/{REPO}/pull/{draft}")


def main():
    raw = sys.stdin.buffer.read(LIMIT+1)
    need(len(raw) <= LIMIT, "size")
    req = json.loads(raw)
    need(type(req["number"]) is int and 0 < req["number"] < 2**31 and req["number"] != 2, "issue")
    need(all(re.fullmatch("[0-9a-f]{40}", req[k]) for k in ("head","base"))
         and re.fullmatch("[A-Za-z0-9_%-]{1,160}", req["event"]), "version")
    research = req["kind"] == "workpad"
    need(req["kind"] in ("draft", "workpad") and set(req) ==
         {"number", "event", "kind", "base", "head", "text" if research else "files"}, "request")
    with tempfile.TemporaryDirectory() as directory, installation("developer", workpad=research) as token:
        os.chdir(directory)
        result = deliver(req, token)
    print(json.dumps(result))


if __name__ == "__main__":
    try:
        main()
    except Exception as e:
        # Never log subprocess arguments, bodies or credentials.
        print("Delivery not confirmed", type(e).__name__, file=sys.stderr)
        sys.exit(1)
