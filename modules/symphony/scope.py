"""Installed path policy for checkout, request and clean Developer reconstruction."""
from fnmatch import fnmatchcase
import json
import os
from pathlib import Path
import re
import subprocess
import sys

# Keep control, secrets, boot, trust and network changes in manual review workflows.
PROTECTED = (
    "modules/symphony/*", "modules/*-drivers.nix", "*/secrets/*", "*/secrets.nix",
    "*/hardware-configuration.nix", "hosts/*/configuration.nix", "hosts/*/home.nix",
    "hosts/*/variables.nix", "hosts/*/symphony.nix", "hosts/*/honk.nix",
    "hosts/*/yamabiko.nix", "hosts/*/media.nix",
    "system/agent-identities.nix", "system/comin-acceptance.nix", "system/system.nix",
    "system/desktop-base.nix", "system/tailscale.nix", "system/v2raya.nix",
    "system/steam.nix", "system/virtualisation.nix",
    "config/desktop-home.nix", "config/gnupg.nix", "config/password-store.nix",
    "config/hermes.nix", "config/misc.nix", "config/v2rayn-autostart.nix",
    "config/honk/*", "config/emacs/source.nix",
)


def check_paths(paths, allowed=None):
    limit = json.loads(os.environ["SYMPHONY_DRAFT_FILES"])
    for name in paths:
        ordinary = re.fullmatch(r"(config|hosts|system|modules)/(?:[A-Za-z0-9_+-][\w.+-]*/)*[A-Za-z0-9_+-][\w.+-]*\.nix", name, re.ASCII)
        if not ordinary and name != "README.org" or any(fnmatchcase(name, p) for p in PROTECTED):
            raise ValueError("protected or invalid path")
        if any(scope is not None and name not in scope for scope in (limit, allowed)):
            raise ValueError("outside installed draft policy")


def validate(base, extra=(), allowed=None):
    # Include all earlier commits on a returning branch, not only this revision.
    raw = subprocess.check_output(["git", "--no-optional-locks", "-c", "core.fsmonitor=false",
                                   "diff", "--no-ext-diff", "--no-renames", "--name-only", "-z", base, "--"])
    changed = set(filter(None, raw.decode().split("\0")))
    paths = changed | set(extra)
    check_paths(paths, allowed)
    for name in paths:
        path = Path(name)
        if (path.resolve() != Path.cwd()/name or not path.is_file() or path.is_symlink()
                or path.stat().st_mode & 0o111 or path.stat().st_size > 256 * 1024):
            raise ValueError("expected regular text file")
    return changed


def field(body, name, default=None):
    text = "\n" + body.replace("\r", "") + "\n"
    if name not in text:
        return default
    parts = text.split("\n### " + name + "\n")
    if len(parts) != 2 or text.count(name) != 1:
        raise ValueError("ambiguous issue field")
    return parts[1].split("\n### ", 1)[0].strip()


def files_allowed(body):
    if not body.strip():
        raise ValueError("empty issue")
    value = field(body, "允许自动交付的文件")
    if value in (None, "", "_No response_"):
        return None
    paths = set(value.splitlines())
    check_paths(paths)
    return paths


def delivery(body):
    mode = field(body, "交付方式")
    allowed = files_allowed(body)
    if mode == "仅调研，回传 Workpad" and allowed is None and os.environ.get("SYMPHONY_WORKPAD") == "1":
        return "workpad", None
    if mode == "配置开发，允许草稿":
        return "draft", allowed
    raise ValueError("explicit delivery mode required")


def public_workpad(text):
    # Public Markdown only. Never convert a private handoff or copy a transcript.
    if not (text.startswith("## Codex Workpad\n") and text.removeprefix("## Codex Workpad\n").strip()
            and len(text.encode()) <= 12 * 1024):
        raise ValueError("workpad format")
    if re.search(r"[@<>\\\x00-\x08\x0b-\x1f]|~/|/(?:Users|home|etc|run|var|tmp|nix|root|srv|opt)(?:/|\s|$)"
                 r"|\.(?:ssh|codex|local|gnupg)/|\b(?:\d{1,3}\.){3}\d{1,3}\b|-----BEGIN ", text, re.I):
        raise ValueError("non-public workpad")
    plain = re.sub(r"https://github\.com/[\w.-]+/[\w.-]+(?:/[\w./+-]*)?(?:#[\w.-]+)?(?=[\s)]|$)", "", text)
    if re.search(r"\w+:/{1,2}|//|\]\(\s*[^)\s]", plain):
        raise ValueError("non-GitHub link")


if __name__ == "__main__":
    if sys.argv[1:] == ["task"]:
        request = json.load(sys.stdin)
        kind, paths = delivery(request["body"])
        print(json.dumps(dict(event=request["event"], kind=kind, files=sorted(paths) if paths else None)))
    else:
        validate("origin/master")
