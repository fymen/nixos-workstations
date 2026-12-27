#!/usr/bin/env bash
# Exercise the pinned release and real App Server, without a login or a model turn.
set -euo pipefail
symphony=$(dirname "$(dirname "$(command -v symphony)")")
tools=$(dirname "$(dirname "$(command -v bwrap)")")
[[ $symphony == /nix/store/*-openai-symphony-* && $tools == /nix/store/*-symphony-test-tools ]]
mounts=()
while read -r path; do
  mounts+=(--ro-bind "$path" "$path")
done < <(nix-store --query --requisites "$symphony" "$tools")

# Expand the inner shell variables only in the empty namespace.
# shellcheck disable=SC2016
timeout 100 bwrap --unshare-all --new-session --die-with-parent --clearenv "${mounts[@]}" \
  --proc /proc --dev /dev --tmpfs /tmp --dir /etc --dir /state --dir /state/.codex \
  --ro-bind "$(realpath -e /etc/ssl/certs/ca-certificates.crt)" /etc/ssl/certs/ca-certificates.crt \
  --symlink "$tools/bin/sh" /bin/sh --symlink "$tools/bin/env" /usr/bin/env \
  --ro-bind "$PWD/WORKFLOW.md" /WORKFLOW.md --ro-bind "$PWD/checks/handshake.exs" /handshake.exs \
  --ro-bind "$PWD/modules/symphony/task.sh" /task.sh \
  --ro-bind "$PWD/modules/symphony/requirements.toml" /etc/codex/requirements.toml \
  --perms 0700 --dir /run/ws-symphony-runtime --setenv SYMPHONY_INSTALL_DIR /run/ws-symphony-runtime \
  --setenv STATE_DIRECTORY /state --setenv SYMPHONY_HOOK /task.sh \
  --setenv HOME /state --setenv PATH "$symphony/bin:$tools/bin" --setenv LANG C.UTF-8 \
  --setenv GITHUB_TOKEN offline-placeholder --setenv SYMPHONY_WORKSPACES /state/work \
  --chdir /state -- "$tools/bin/bash" -euc '
    codex --version
    (
      unset GITHUB_TOKEN
      export HOME=/var/lib/ws-symphony-native
      mkdir -p "$HOME"/{.codex,handoff,logs,work/GH-91} /run/ws-symphony-tracker
      cd "$HOME/work/GH-91"
      for f in "$HOME/.codex/auth.json" "$HOME/handoff/test" "$HOME/logs/test" /run/ws-symphony-runtime/test /run/ws-symphony-tracker/WORKFLOW.md /run/ws-symphony-draft.sock; do
        echo offline > "$f"
      done
      codex -c sandbox_mode=\"workspace-write\" sandbox -- bash -euc "
        for f in \$HOME/.codex/auth.json \$HOME/handoff/test \$HOME/logs/test /run/ws-symphony-runtime/test /run/ws-symphony-tracker/WORKFLOW.md /run/ws-symphony-draft.sock; do
          if cat \"\$f\" >/dev/null 2>&1; then exit 1; fi
        done
        touch README.org && test -r README.org"
      echo "Codex workspace writes and denial of access to sensitive paths verified"
    )
    symphony --i-understand-that-this-will-be-running-without-the-usual-guardrails \
      --logs-root /state /WORKFLOW.md > /tmp/startup 2>&1 &
    runner=$!
    for i in {1..100}; do
      kill -0 "$runner" || { echo "Symphony failed to initialize"; exit 1; }
      if grep -qs "github_api_request" log/symphony.log*; then break; fi
      sleep 0.4
    done
    grep -qs "github_api_request" log/symphony.log*
    kill "$runner"
    wait "$runner" || true
    echo "Official GitHub tracker reached the offline network boundary"

    # Use the bundled release modules. No second app-server protocol client.
    test ! -e "$HOME/.local/share/.burrito"
    roots=("$SYMPHONY_INSTALL_DIR"/.burrito/symphony_*)
    bins=("${roots[0]}"/erts-*/bin)
    boot=("${roots[0]}"/releases/*/start_clean.boot)
    export ROOTDIR="${roots[0]}" BINDIR="${bins[0]}" PROGNAME=erl EMU=beam
    test -x "$BINDIR/erlexec"
    exec "$BINDIR/erlexec" -noshell -boot "${boot[0]%.boot}" -boot_var RELEASE_LIB "$ROOTDIR/lib" \
      -s elixir start_cli -extra /handshake.exs
  '
