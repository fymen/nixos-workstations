"""Installed path policy for checkout, request and clean Developer reconstruction."""
from fnmatch import fnmatchcase
import json
import os
from pathlib import Path
import re
import subprocess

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


if __name__ == "__main__":
    validate("origin/master")
