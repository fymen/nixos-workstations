#!/usr/bin/env bash
# Hooks and owner check shared by the installed workflow and the Developer service.
set -euo pipefail
umask 077
# Tracker filters labels. Only the owner can request a run on their own
# current Issue. The publisher rechecks this event and the owner's exact file list.
request() {
  local query number=$1 since token=${GITHUB_TOKEN:-}
  unset GITHUB_TOKEN
  [[ -f ${SYMPHONY_SINCE:?} && ! -L $SYMPHONY_SINCE && $(stat -c %u:%a "$SYMPHONY_SINCE") == 0:644 ]] || return 1
  since=$(<"$SYMPHONY_SINCE")
  [[ $since =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] || return 1
  if [[ -z $token ]]; then
    token=$(sed -n 's/^    token: //p' "${SYMPHONY_WORKFLOW:?}" | jq -esr 'select(length==1) | .[0] | strings | select(length>0)')
  fi
  [[ $number =~ ^[1-9][0-9]*$ && $number != 2 ]] || return 1
  # $n is a GraphQL variable.
  # shellcheck disable=SC2016
  query='query($n:Int!){repository(owner:"fymen",name:"nixos-workstations"){
    databaseId issue(number:$n){
      state locked body lastEditedAt author{... on User{databaseId}}
      timelineItems(last:1,itemTypes:[LABELED_EVENT,UNLABELED_EVENT,REOPENED_EVENT,RENAMED_TITLE_EVENT]){
        nodes{__typename ... on LabeledEvent{id createdAt actor{... on User{databaseId}} label{name}}}
      }
    }
  }}'
  printf 'Authorization: Bearer %s\n' "${token:?}" |
    curl -qfsS --max-time 25 --header @- --json "$(jq -nc --arg q "$query" --argjson n "$number" \
      '{query:$q,variables:{n:$n}}')" https://api.github.com/graphql |
    jq -ec --arg since "$since" '
      select(.errors == null) | .data.repository | select(.databaseId == 1511535466)
      | .issue | select(.state == "OPEN" and .locked == false and .author.databaseId == 15723862)
      | .body as $body | .lastEditedAt as $edit | .timelineItems.nodes[0]
      | select(.__typename == "LabeledEvent" and .actor.databaseId == 15723862
               and .label.name == "symphony:ready" and (.createdAt | fromdateiso8601) > ($since | fromdateiso8601)
               and ($edit == null or $edit < .createdAt))
      | .id | select(type == "string" and length > 0) | {event: @uri, body: $body}'
}

if [[ ${BASH_SOURCE[0]} == "$0" && ${1:-} == scope ]]; then request "$2"; exit; fi
ticket=${PWD##*/}
[[ $ticket =~ ^GH-([1-9][0-9]*)$ ]] || exit 1
number=${BASH_REMATCH[1]}
[[ $number != 2 && $(pwd -P) == "$(realpath -e "${STATE_DIRECTORY:?}")/work/$ticket" ]] || exit 1
out=$STATE_DIRECTORY/handoff/$ticket
marker=.git/symphony-event

# One directory per GitHub label event, retained across service restarts.
prepare() {
  local event=$1 branch=codex/gh-$number
  [[ $event =~ ^[A-Za-z0-9_%-]+$ && ! -e "$out/$event" && ! -e .git ]] || exit 1
  git clone --quiet --no-tags --branch master https://github.com/fymen/nixos-workstations.git .
  if git show-ref --quiet --verify "refs/remotes/origin/$branch"; then
    git merge-base --is-ancestor origin/master "origin/$branch"
    git diff --quiet origin/master "origin/$branch" -- . ':(exclude)README.org' ':(exclude)docs/notes/*.org'
    git switch --quiet --track "origin/$branch"
  else
    git switch --quiet -c "$branch"
  fi
  # The installed workflow and policy, never a PR's replacement, govern the run.
  sha256sum --quiet -c "${SYMPHONY_POLICY:?}"
  [[ ! -e .codex && ! -L .codex ]]
  mkdir -p "$out"
  mkdir "$out/$event"
  printf '%s\n' "$event" > "$marker"
}

# after_run also runs on failure. Preserve the checkout, never publish it.
save() {
  [[ -f $marker ]] || return 0
  local event
  read -r event < "$marker"
  [[ $event =~ ^[A-Za-z0-9_%-]+$ && -d "$out/$event" && ! -e "$out/$event/tree" ]] || exit 1
  saved=$out/$event/tree
  mv -Tn -- "$(pwd -P)" "$saved"
  [[ ! -e "$PWD" ]]
}

[[ ${BASH_SOURCE[0]} == "$0" ]] || return 0
case "${1:-}" in
  prepare)
    event=$(request "$number" | jq -er .event)
    unset GITHUB_TOKEN
    prepare "$event"
    ;;
  finish)
    unset GITHUB_TOKEN saved
    save
    if [[ -n ${saved:-} && -f "$saved/.local/draft.request" ]]; then
      cd "$saved"
      workstation-submit --forward "$number"
    fi
    ;;
  save) save ;;
  *) exit 2 ;;
esac
