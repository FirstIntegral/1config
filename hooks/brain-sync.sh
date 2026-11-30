#!/usr/bin/env bash
# brain-sync.sh — pull ~/.agents forward to match origin/main.
#
# Runs at login from the boot dashboard; safe to run anytime:
#   bash ~/.agents/hooks/brain-sync.sh
#
# Guarantees:
#   * only ever talks to a URL listed in BRAIN_REMOTE (never a stale or swapped URL)
#   * fast-forward only — never rewrites local commits, never clobbers local edits
#   * never prompts (ssh BatchMode) and never hangs (fetch is time-bounded)
#   * only takes commits signed by a key in BRAIN_SIGNERS or this machine's own
#     signing key (hooks/verify-incoming.sh). The dashboard runs setup.sh on
#     what this pulls, so an unsigned push must not become code at login.
#
# Exit codes:
#   0   up to date, or fast-forwarded to origin/main
#   1   fetch failed (offline / auth / remote unreachable)
#   2   local is ahead (unpushed commits) — nothing pulled
#   3   local is behind but the tree has uncommitted edits — nothing pulled
#   4   divergence / not a repo / wrong branch / URL not in BRAIN_REMOTE — human needed
#   5   behind or diverged, and the incoming commits were made on github.com
#       (web-flow signature) — nothing pulled; review, then pull by hand
#   6   behind or diverged, and an incoming commit is unsigned or signed by an
#       unlisted key — nothing pulled
#   7   behind, and an incoming commit changes who the brain trusts (BRAIN_REMOTE,
#       BRAIN_SIGNERS, BRAIN_SIGNERS.asc) — nothing pulled. A person takes it:
#       `1config pull` in a terminal (this script with --ask) shows the diff and
#       asks. Without --ask, which is how the login runs it, nobody is asked.
set -euo pipefail

AGENTS_HOME="${AGENTS_HOME:-$HOME/.agents}"
BRANCH="main"
FETCH_TIMEOUT="${BRAIN_SYNC_FETCH_TIMEOUT:-45}"
ask=0
case "${1:-}" in
  --ask) ask=1 ;;
  '') ;;
  *) echo "brain-sync: unknown argument: $1" >&2; exit 4 ;;
esac

git -C "$AGENTS_HOME" rev-parse --git-dir >/dev/null 2>&1 \
  || { echo "brain-sync: $AGENTS_HOME is not a git repo" >&2; exit 4; }
[ "$(realpath "$(git -C "$AGENTS_HOME" rev-parse --show-toplevel)")" = "$(realpath "$AGENTS_HOME")" ] \
  || { echo "brain-sync: $AGENTS_HOME is not the repo root" >&2; exit 4; }
[ "$(git -C "$AGENTS_HOME" branch --show-current)" = "$BRANCH" ] \
  || { echo "brain-sync: not on branch $BRANCH" >&2; exit 4; }

_script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck disable=SC1091
source "$_script_dir/brain-remote.sh"
brain_remote_load "$AGENTS_HOME/BRAIN_REMOTE" || {
  echo "brain-sync: $AGENTS_HOME/BRAIN_REMOTE missing or empty" >&2
  exit 4
}

mapfile -t fetch_urls < <(git -C "$AGENTS_HOME" remote get-url --all origin 2>/dev/null || true)
[ "${#fetch_urls[@]}" -gt 0 ] || { echo "brain-sync: no origin fetch URL" >&2; exit 4; }
for url in "${fetch_urls[@]}"; do
  brain_remote_ok "$url" || { echo "brain-sync: refusing origin not in BRAIN_REMOTE: $url" >&2; exit 4; }
done

# BatchMode: never prompt for a passphrase at boot (ssh-agent must already hold the key).
export GIT_SSH_COMMAND="${GIT_SSH_COMMAND:-ssh -o BatchMode=yes -o ConnectTimeout=10}"

# --no-tags: this pull is about one branch. A tag that came along would only be
# another name the next command could resolve by mistake.
if ! timeout "$FETCH_TIMEOUT" git -C "$AGENTS_HOME" fetch -q --no-tags origin \
     "+refs/heads/$BRANCH:refs/remotes/origin/$BRANCH"; then
  echo "brain-sync: fetch failed (offline or key not available)" >&2
  exit 1
fi

# Full ref names, resolved once. A short name such as `main` is a tag first when
# a tag of that name exists. Every later step uses these two ids, so what the
# gate checked is what the merge takes.
local_sha="$(git -C "$AGENTS_HOME" rev-parse --verify "refs/heads/$BRANCH")"
remote_sha="$(git -C "$AGENTS_HOME" rev-parse --verify "refs/remotes/origin/$BRANCH")"

behind="$(git -C "$AGENTS_HOME" rev-list --count "$local_sha..$remote_sha")"
ahead="$(git -C "$AGENTS_HOME" rev-list --count "$remote_sha..$local_sha")"

if [ "$behind" -eq 0 ] && [ "$ahead" -eq 0 ]; then
  echo "up to date"
  exit 0
fi

if [ "$behind" -eq 0 ]; then
  echo "$ahead local commit(s) ahead — not pulling"
  exit 2
fi

if [ "$ahead" -gt 0 ]; then
  # A person is about to merge these by hand. Say first whether they are signed.
  fork_sha="$(git -C "$AGENTS_HOME" merge-base "$local_sha" "$remote_sha" 2>/dev/null || true)"
  gate_rc=0
  gate_out="$(bash "$_script_dir/verify-incoming.sh" "$AGENTS_HOME" "${fork_sha:-$local_sha}" "$remote_sha" 2>&1)" || gate_rc=$?
  if [ "$gate_rc" -eq 5 ]; then
    echo "diverged ($behind behind, $ahead ahead), not pulled — $gate_out"
    exit 5
  elif [ "$gate_rc" -ne 0 ]; then
    echo "diverged ($behind behind, $ahead ahead), NOT pulled — $gate_out" >&2
    exit 6
  fi
  echo "diverged from origin/$BRANCH ($behind behind, $ahead ahead) — needs a manual merge" >&2
  exit 4
fi

# behind only. Never pull over uncommitted local edits.
if [ -n "$(git -C "$AGENTS_HOME" status --porcelain)" ]; then
  echo "$behind commit(s) behind but tree dirty — not pulling"
  exit 3
fi

# origin can be written by anything that holds a push credential. The signing
# key is a separate secret, so the fast-forward waits on it.
gate_rc=0
gate_out="$(bash "$_script_dir/verify-incoming.sh" "$AGENTS_HOME" "$local_sha" "$remote_sha" 2>&1)" || gate_rc=$?
if [ "$gate_rc" -eq 5 ]; then
  echo "$behind behind, not pulled — $gate_out"
  exit 5
elif [ "$gate_rc" -ne 0 ]; then
  echo "$behind behind, NOT pulled — $gate_out" >&2
  exit 6
fi

# A signed commit can still be one that an agent was talked into: the agent signs
# with the owner's key. A change to who this brain trusts is taken by a person.
# Everything else goes through as before.
held="$(bash "$_script_dir/person-gate.sh" changed-range "$AGENTS_HOME" "$local_sha" "$remote_sha" | tr '\n' ' ')"
held="${held% }"
if [ -n "$held" ]; then
  if [ "$ask" != 1 ]; then
    echo "$behind behind, not pulled — origin changes who the brain trusts ($held); run in a terminal: 1config pull"
    exit 7
  fi
  if ! bash "$_script_dir/person-gate.sh" incoming "$AGENTS_HOME" "$local_sha" "$remote_sha"; then
    echo "$behind behind, not pulled — the change to who the brain trusts ($held) was not confirmed"
    exit 7
  fi
fi

if ! git -C "$AGENTS_HOME" merge --ff-only "$remote_sha" >/dev/null; then
  echo "brain-sync: non-fast-forward divergence — needs a manual merge" >&2
  exit 4
fi

echo "fast-forwarded $behind commit(s) → matches origin/$BRANCH"
exit 0
