"""Prepare isolated tasks and review changes. Previews use local Git only."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys

import maintenance as m

REPOSITORY = "fymen/nixos-workstations"
BASE = "refs/remotes/origin/master"
TASK = re.compile(r"[a-z0-9]+(?:-[a-z0-9]+)*")
SHA = re.compile(r"[0-9a-f]{40}")


def git(*args):
    return os.fsdecode(m.run(["git", "--no-optional-locks", *args]).stdout).rstrip("\n")


def commit(ref):
    return git("rev-parse", "--verify", "--end-of-options", ref + "^{commit}")


def check_slug(slug):
    if len(slug) > 64 or not TASK.fullmatch(slug):
        raise ValueError("Use a short lowercase task name with single hyphens")


def worktree(task, create):
    check_slug(task)
    branch = "codex/" + task
    base = commit(BASE)
    # The first entry is the main checkout, even from a linked worktree.
    first = git("worktree", "list", "--porcelain", "-z").split("\0", 1)[0]
    main = Path(first.removeprefix("worktree "))
    if not main.is_absolute():
        raise ValueError("Could not identify the main checkout")
    path = main.with_name(f"{main.name}-codex-{task}")
    if os.path.lexists(path) or git("for-each-ref", "--format=%(refname)",
                                   "refs/heads/" + branch, "refs/remotes/origin/" + branch):
        raise ValueError("Task branch or worktree already exists")
    if create:
        git("worktree", "add", "--no-track", "-b", branch, str(path), base)
    return {"branch": branch, "base": base, "path": str(path), "created": create}


def review():
    return {"branch": git("branch", "--show-current"), "head": commit("HEAD")}


def draft(report, revision):
    """Return a verified local proposal. Publication belongs to the trusted broker."""
    import honk_snapshot
    if not revision:
        return {"published": False}
    if revision != report["head"] or report["branch"] != "codex/" + honk_snapshot.task():
        raise ValueError("Unexpected snapshot reference")
    try:
        result = honk_snapshot.run("verify", revision)
    except honk_snapshot.Blocked as exc:
        raise ValueError("Snapshot changed") from exc
    return dict(result, published=False)
