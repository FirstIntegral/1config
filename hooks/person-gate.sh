#!/usr/bin/env bash
# person-gate.sh — a change to who this brain trusts is published by a person.
#
# Going out (this checkout against what origin has):
#   bash hooks/person-gate.sh changed REPO [BASE]   # the trust files that differ from BASE, one per line
#   bash hooks/person-gate.sh ask     REPO [BASE]   # sync.sh: exit 0 when none differ, or a person agreed
#   bash hooks/person-gate.sh report  REPO [BASE]   # sync.sh --dry-run: say what ask would hold, exit 0
#   bash hooks/person-gate.sh print   REPO          # one line per trust file: name and content hash
# Coming in (the commits a pull is about to take, OLD..NEW):
#   bash hooks/person-gate.sh changed-range REPO OLD NEW   # the trust files those commits change
#   bash hooks/person-gate.sh incoming      REPO OLD NEW   # exit 0 when none, or a person agreed
#
# The trust files:
#   BRAIN_REMOTE       where this brain pulls code from, and pushes to
#   BRAIN_SIGNERS      whose signature a login pull installs
#   BRAIN_SIGNERS.asc  those keys themselves
# A change to one of them is code that runs at every login on every machine that
# follows this repo. Agents work here without prompts and sign with the owner's
# key, so the signature on such a commit says nothing about who wanted it.
#
# BASE is the last state origin had (refs/remotes/origin/main). "Differ" covers
# an edit that is not committed, a commit that is not pushed, a deleted file,
# and a new one. No BASE (a repo that never fetched) counts every trust file as
# changed.
#
# ask and incoming show the diff and read the answer from /dev/tty, not from
# stdin: a pipe cannot answer it, and a shell with no terminal (an agent's, cron,
# CI) is refused with the command for the person to run. The answer is the two
# words
#   change trust
#
# Both directions are held, because the two machines of one owner are two
# places where text can steer an agent. The pull at login (hooks/brain-sync.sh)
# never asks: it reports the hold and takes nothing, and every other commit is
# taken as before. `1config pull`, run by a person, asks.
#
# Limits, on purpose and written down in SECURITY.md: this holds the scripted
# path. An agent that runs plain `git push`, that edits this file or sync.sh
# first, or that fakes a terminal goes around it. Those are choices, not slips.
# An edit that is not published still acts on this machine at once.
#
# Exit 0 nothing to hold, or a person agreed · 3 held · 2 usage.
set -uo pipefail

FILES=(BRAIN_REMOTE BRAIN_SIGNERS BRAIN_SIGNERS.asc)
ANSWER="change trust"
mode="${1:-}"
repo="${2:-}"
base="${3:-}"
new="${4:-}"
case "$mode" in
  changed|ask|report|print) ;;
  changed-range|incoming)
    [ -n "$base" ] && [ -n "$new" ] || { echo "person-gate: $mode needs OLD and NEW" >&2; exit 2; } ;;
  *) sed -n '2,11p' "$0" >&2; exit 2 ;;
esac
[ -d "$repo" ] || { echo "person-gate: $repo is not a directory" >&2; exit 2; }
range=0
case "$mode" in changed-range|incoming) range=1 ;; esac

has_base() { [ -n "$base" ] && git -C "$repo" rev-parse -q --verify "$base^{commit}" >/dev/null 2>&1; }

changed() {
  local f
  {
    if [ "$range" = 1 ]; then
      git -C "$repo" diff --name-only "$base" "$new" -- "${FILES[@]}" 2>/dev/null
    elif has_base; then
      git -C "$repo" diff --name-only "$base" -- "${FILES[@]}" 2>/dev/null
      # Untracked files are not in a diff. An ignored one is not a file of this repo.
      git -C "$repo" status --porcelain -- "${FILES[@]}" 2>/dev/null | sed 's/^...//'
    else
      for f in "${FILES[@]}"; do
        if [ -e "$repo/$f" ]; then printf '%s\n' "$f"; fi
      done
    fi
  } | sort -u
}

if [ "$mode" = print ]; then
  for f in "${FILES[@]}"; do
    if [ -f "$repo/$f" ]; then
      printf '%s %s\n' "$f" "$(git -C "$repo" hash-object -- "$f" 2>/dev/null)"
    else
      printf '%s absent\n' "$f"
    fi
  done
  exit 0
fi

list="$(changed)"
if [ "$mode" = changed ] || [ "$mode" = changed-range ]; then
  [ -z "$list" ] || printf '%s\n' "$list"
  exit 0
fi
[ -n "$list" ] || exit 0

names="$(printf '%s' "$list" | tr '\n' ' ')"
names="${names% }"
shown="$({
if [ "$range" = 1 ]; then
  echo "  trust    origin changes who the brain trusts: $names"
else
  echo "  trust    this run changes who the brain trusts: $names"
fi
while IFS= read -r f; do
  if [ "$range" = 1 ]; then
    if ! git -C "$repo" cat-file -e "$new:$f" 2>/dev/null; then
      echo "    $f is deleted"
    elif git -C "$repo" cat-file -e "$base:$f" 2>/dev/null; then
      git -C "$repo" --no-pager diff --no-color "$base" "$new" -- "$f" 2>/dev/null | sed -n '5,$p' | sed 's/^/    /'
    else
      echo "    $f is new:"
      git -C "$repo" show "$new:$f" 2>/dev/null | sed 's/^/    + /' | head -n 40
    fi
  elif has_base && git -C "$repo" cat-file -e "$base:$f" 2>/dev/null; then
    if [ -e "$repo/$f" ]; then
      git -C "$repo" --no-pager diff --no-color "$base" -- "$f" 2>/dev/null | sed -n '5,$p' | sed 's/^/    /'
    else
      echo "    $f is deleted"
    fi
  else
    echo "    $f is new:"
    sed 's/^/    + /' "$repo/$f" 2>/dev/null | head -n 40
  fi
done <<<"$list"
})"
printf '%s\n' "$shown"

if [ "$mode" = report ]; then
  echo "  trust    a real run stops here until a person, at a terminal, types: $ANSWER"
  exit 0
fi

# The answer comes from the terminal that runs this, or from nowhere.
if ! (exec 3<>/dev/tty) 2>/dev/null; then
  {
    if [ "$range" = 1 ]; then
      echo "person-gate: held. origin changes $names, and that is taken by a person, not by an agent or at login."
      echo "  Nothing was pulled. The owner runs this, in a terminal, and reads the lines above:"
      echo "    bash $repo/bin/1config pull"
    else
      echo "person-gate: held. A change to $names is published by a person, not by an agent."
      echo "  There is no terminal here. The owner runs this, in a terminal, and reads the lines above:"
      echo "    bash $repo/sync.sh -m \"<subject>\""
      echo "  Nothing was committed. The owner decides whether the change stays."
    fi
  } >&2
  exit 3
fi
exec 3<>/dev/tty
# A caller may capture or pipe stdout. The person still reads the diff above the question.
[ -t 1 ] || printf '%s\n' "$shown" >&3
if [ "$range" = 1 ]; then
  printf '  Take this change to who the brain trusts? Type "%s" to go on: ' "$ANSWER" >&3
else
  printf '  Publish this change to who the brain trusts? Type "%s" to go on: ' "$ANSWER" >&3
fi
reply=""
IFS= read -r reply <&3 || reply=""
exec 3>&-
if [ "$reply" = "$ANSWER" ]; then
  echo "  trust    confirmed at the terminal"
  exit 0
fi
echo "person-gate: held. The answer was not \"$ANSWER\"; nothing is taken or committed." >&2
exit 3
