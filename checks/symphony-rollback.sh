#!/usr/bin/env bash
# Trusted host only. Exercise the actual spare bundle on an exact Git tree.
set -euo pipefail
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_COUNT=0
bundle=$(realpath -e "${1:?expected a reviewed rollback bundle}")
rev=${2:?expected the full target commit}
[[ $bundle == /nix/store/*-workstation-symphony-units && $rev =~ ^[a-f0-9]{40}$ ]]
[[ $(git rev-parse --verify "$rev^{commit}") == "$rev" ]]

unit=$bundle/symphony.service
writer=$bundle/ws-symphony-draft@.service
field() { sed -n "s/^Environment=\"$1=\\(.*\\)\"$/\\1/p" "$2"; }
for key in SYMPHONY_HOOK SYMPHONY_POLICY SYMPHONY_DRAFT_FILES SYMPHONY_WORKPAD; do
  value=$(field "$key" "$unit")
  [[ -n $value && $value == "$(field "$key" "$writer")" ]]
  export "$key=$value"
done
[[ $SYMPHONY_WORKPAD == 0 && $SYMPHONY_DRAFT_FILES == null ]]
[[ -f $SYMPHONY_POLICY && -f $SYMPHONY_HOOK ]]
grep -qxF 'LoadCredentialEncrypted=symphony-workstation-developer:/etc/credstore.encrypted/symphony-workstation-developer.cred' "$writer"

tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
git init -q --bare -b master "$tmp/origin"
GIT_ALLOW_PROTOCOL=file git -C "$tmp/origin" fetch -q --no-tags "$PWD" "$rev:refs/heads/master"
mounts=()
while read -r path; do mounts+=(--ro-bind "$path" "$path"); done < <(nix-store -qR "$bundle")
unit_path=$(field PATH "$unit")
unit_bin() { PATH="$unit_path" command -v "$1"; }
# No host HOME, login, network, running socket or writable checkout enters this test.
"$(unit_bin bwrap)" --unshare-all --new-session --die-with-parent --clearenv "${mounts[@]}" \
  --ro-bind "$tmp/origin" /origin --proc /proc --dev /dev --tmpfs /tmp \
  --symlink "$(unit_bin sh)" /bin/sh --symlink "$(unit_bin env)" /usr/bin/env \
  --setenv PATH "$unit_path" --setenv HOME /tmp --setenv LANG C.UTF-8 --setenv NIX_REMOTE dummy:// \
  --setenv SYMPHONY_DRAFT_FILES "$SYMPHONY_DRAFT_FILES" --setenv SYMPHONY_WORKPAD "$SYMPHONY_WORKPAD" \
  --setenv SYMPHONY_POLICY "$SYMPHONY_POLICY" --setenv SYMPHONY_HOOK "$SYMPHONY_HOOK" \
  bash -eu -o pipefail -s -- "$rev" <<'OFFLINE'
export GIT_ALLOW_PROTOCOL=file GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=url.file:///origin.insteadOf
export GIT_CONFIG_VALUE_0=https://github.com/fymen/nixos-workstations.git STATE_DIRECTORY=/tmp/state
# Refusal must come from the packaged writer policy, not a missing credential.
python3 -IB - "$(dirname "$SYMPHONY_HOOK")" <<'PY'
import sys
sys.path.insert(0, sys.argv[1])
from identity import installation
try:
    with installation("developer", workpad=True):
        raise AssertionError("unexpected Issues grant")
except ValueError as error:
    assert str(error) == "writer"
PY
scope() {
  jq -nc --arg body "### 交付方式
$1" '{event:"offline",body:$body}' | python3 -IB "$(dirname "$SYMPHONY_HOOK")/scope.py" task
}
if scope '仅调研，回传 Workpad' 2>/dev/null; then exit 1; fi
scope '配置开发，允许草稿

### 允许自动交付的文件
config/mpv.nix' | jq -e '.kind=="draft" and .files==["config/mpv.nix"]' >/dev/null
work=$STATE_DIRECTORY/work/GH-91
mkdir -p "$work"
checkout() (cd "$work"; bash -ec 'source "$SYMPHONY_HOOK"; prepare offline draft')
checkout
cd "$work"
[[ $(git rev-parse HEAD) == "$1" ]]
[[ -f config/mpv.nix && ! -L config/mpv.nix ]]
printf '\n# Offline rollback test.\n' >> config/mpv.nix
workstation-submit --draft
bash "$SYMPHONY_HOOK" save
cd /tmp
[[ $(stat -c %s "$STATE_DIRECTORY/handoff/GH-91/offline/tree/.local/delivery.request") == 64 ]]
mkdir "$work"
if checkout; then exit 1; fi
echo "Draft prepared on $1; research and replay rejected. No delivery attempted."
OFFLINE
