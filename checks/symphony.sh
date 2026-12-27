#!/usr/bin/env bash
# Real Git only, with a disposable file:// origin. No service or API test double.
set -euo pipefail
# The pinned Workflow parser splits on byte 0x85 even inside UTF-8 characters.
if LC_ALL=C grep -q $'\x85' WORKFLOW.md; then
  echo "Symphony 0.0.3 would split this WORKFLOW.md inside a character. Put prose in the Skill." >&2
  exit 1
fi
hook=$PWD/modules/symphony/task.sh
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
unset GH_TOKEN GITHUB_TOKEN GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
export HOME=$scratch GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_ALLOW_PROTOCOL=file
export STATE_DIRECTORY=$scratch
origin=$scratch/fixture
python3 -IB checks/symphony-draft.py
git init -q -b master "$origin"
echo original > "$origin/README.org"
git -C "$origin" add README.org
git -C "$origin" -c user.name=Test -c user.email=test@example.invalid commit -qm initial
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0="url.file://$origin.insteadOf"
export GIT_CONFIG_VALUE_0=https://github.com/fymen/nixos-workstations.git

export SYMPHONY_DRAFT_FILES=null
export SYMPHONY_POLICY=$scratch/policy
(cd "$origin" && sha256sum README.org) > "$SYMPHONY_POLICY"
work=$scratch/work/GH-91
saved=$scratch/handoff/GH-91
mkdir -p "$work" "$scratch/work/GH-2"
if (cd "$scratch/work/GH-2" && bash "$hook" save); then exit 1; fi
checkout() (
  cd "$work"
  # shellcheck source=modules/symphony/task.sh
  source "$hook"
  prepare "$1" draft
)
# A stale release must reject the checkout before claiming the event.
printf 'incompatible\n' > "$origin/README.org"
git -C "$origin" -c user.name=Test -c user.email=test@example.invalid commit -qam incompatible
if (cd "$work" && bash -ec 'source "$1"; prepare first draft' -- "$hook") >/dev/null 2>&1; then exit 1; fi
[[ ! -e "$work/.git" && ! -e "$saved/first" ]]
git -C "$origin" -c user.name=Test -c user.email=test@example.invalid revert --no-edit HEAD >/dev/null
checkout first
[[ $(git -C "$work" branch --show-current) == codex/gh-91 ]]
echo edited > "$work/README.org"
echo added > "$work/untracked.org"
(cd "$work" && bash "$hook" save)
[[ ! -e $work && $(cat "$saved/first/tree/README.org") == edited ]]
[[ $(cat "$saved/first/tree/untracked.org") == added ]]
git -C "$saved/first/tree" diff --exit-code --cached

mkdir "$work"
if checkout first; then exit 1; fi
(cd "$work" && bash "$hook" save)
[[ ! -e "$work/.git" ]]
git -C "$origin" branch codex/gh-91
# An out-of-date draft must not strand a .git directory or consume a new event.
git -C "$origin" -c user.name=Test -c user.email=test@example.invalid commit --allow-empty -qm advance
if (cd "$work" && bash -ec 'source "$1"; prepare revision draft' -- "$hook"); then exit 1; fi
[[ ! -e "$work/.git" && ! -e "$saved/revision" ]]
git -C "$origin" switch -q codex/gh-91
git -C "$origin" merge --ff-only -q master
git -C "$origin" switch -q master
echo keep > "$work/.unrelated"
if (cd "$work" && bash -ec 'source "$1"; prepare revision draft' -- "$hook"); then exit 1; fi
[[ $(cat "$work/.unrelated") == keep && ! -e "$saved/revision" ]]
mv "$work/.unrelated" "$scratch/kept"
checkout revision
[[ $(git -C "$work" rev-parse --abbrev-ref '@{upstream}') == origin/codex/gh-91 ]]
mkdir "$saved/revision/tree"
if (cd "$work" && bash "$hook" save); then exit 1; fi
[[ -d "$work/.git" && $(cat "$saved/first/tree/README.org") == edited ]]
echo "Git checkout, handoff, duplicate, revision and collision checks passed"
