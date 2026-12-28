#!/usr/bin/env bash
# verify.sh — consistency check for the whole ~/.agents ecosystem.
#
# After ANY edit under ~/.agents/, run:
#   bash ~/.agents/setup.sh     # install/sync + verify (preferred)
#   bash ~/.agents/verify.sh    # check-only (this file)
#
# Exit 0 = all green. Exit 1 = at least one FAIL.
set -euo pipefail

AGENTS_HOME="${AGENTS_HOME:-$HOME/.agents}"
CANON="$AGENTS_HOME/AGENTS.md"
SETUP="$AGENTS_HOME/SETUP.md"
HOOKS="$AGENTS_HOME/hooks"
GUARD_DIR="$HOME/cron-jobs/agents-symlink-guard"
MEM_GUARD_DIR="$HOME/cron-jobs/claude-memory-guard"
UPD_DIR="$HOME/cron-jobs/ai-terminal-tools-update-on-boot"
UPD_SRC="$AGENTS_HOME/updater"
TEMPLATE="$AGENTS_HOME/project-template"
fail=0
nfails=0
warns=0

# has PATTERN... — "does the piped text match", for use after a pipe. It reads
# all of its input before it searches. grep -q stops at the first match, the
# writer then dies of SIGPIPE, and under pipefail the pipeline is false although
# the text was found (and `! writer | grep -q X` is then true although X is
# there). Some greps stop early with output to /dev/null as well, so the input
# is taken whole first and grep reads it from a here-string.
has() {
  local _has_text
  _has_text="$(cat)"
  grep -q "$@" <<<"$_has_text"
}
ok()   { echo "  OK    $*"; }
bad()  { echo "  FAIL  $*"; fail=1; nfails=$((nfails + 1)); }
note() { echo "  WARN  $*"; warns=$((warns + 1)); }
info() { echo "  INFO  $*"; }               # transient state, not a defect — never counts as a warning

# Scope. The default checks the repo and this machine. --repo checks only what a
# clone carries (fixtures, self-tests, doc parity), so CI and a login run one file.
SCOPE=all
case "${1:-}" in
  --repo) SCOPE=repo ;;
  '') ;;
  *) echo "usage: verify.sh [--repo]" >&2; exit 2 ;;
esac
machine() { [ "$SCOPE" = all ]; }

# One scratch root for every fixture. Removed on any exit.
VTMP="$(mktemp -d)"
_vtmp_extra=()
_vtmp_cleanup() {
  local d
  # A fixture gpg home starts an agent. Stop it before the directory goes.
  for d in "$VTMP"/gnupg-*; do
    [ -d "$d" ] && gpgconf --homedir "$d" --kill all >/dev/null 2>&1 || true
  done
  rm -rf "$VTMP" ${_vtmp_extra[@]+"${_vtmp_extra[@]}"} || true
}
trap _vtmp_cleanup EXIT

# Fixtures never see this machine's git config, ssh config, owner, or forks.
printf '%s\n' '[user]' '	name = verify' '	email = verify@local' \
  '[init]' '	defaultBranch = main' '[commit]' '	gpgsign = false' \
  '[tag]' '	gpgSign = false' > "$VTMP/gitconfig"
printf '%s\n' 'https://github.com/fixture-owner/brain.git' \
  'git@github.com:fixture-owner/brain.git' > "$VTMP/brain-remote"
printf '%s\n' 'fixture-owner/omalauncher fixture-parent/omalauncher' > "$VTMP/fork-parents"
fixture_env_on() {
  export GIT_CONFIG_GLOBAL="$VTMP/gitconfig" GIT_CONFIG_NOSYSTEM=1 GIT_URL_SSH_CONFIG=/dev/null
  export BRAIN_REMOTE_FILE="$VTMP/brain-remote" FORK_PARENTS_FILE="$VTMP/fork-parents"
}
fixture_env_off() {
  unset GIT_CONFIG_GLOBAL GIT_CONFIG_NOSYSTEM GIT_URL_SSH_CONFIG BRAIN_REMOTE_FILE FORK_PARENTS_FILE
}

# Run a fixture file. It prints `ok <what>` or `FAIL <what>` per case and exits
# nonzero when a case failed. Each line becomes a check here. A file that dies
# without a FAIL line, or that ran no case, is a failure: a crash is not green.
# The name a check prints for a document. The scratch file is the rules as a whole.
_docname() {
  case "$1" in
    "$RULES") echo "AGENTS.md + playbooks/" ;;
    *) basename "$1" ;;
  esac
}

run_fixtures() {
  local f="$1" out rc=0 line n=0 nbad=0
  if [ ! -f "$f" ]; then
    bad "fixture file missing: ${f##*/}"
    return 0
  fi
  out="$(bash "$f" 2>&1)" || rc=$?
  while IFS= read -r line; do
    case "$line" in
      'ok '*)   ok "${line#ok }"; n=$((n + 1)) ;;
      'FAIL '*) bad "${line#FAIL }"; n=$((n + 1)); nbad=$((nbad + 1)) ;;
    esac
  done <<<"$out"
  if [ "$rc" -ne 0 ] && [ "$nbad" -eq 0 ]; then
    bad "${f##*/} stopped early (exit $rc): $(printf '%s\n' "$out" | tail -n 3 | tr '\n' ' ')"
  elif [ "$n" -eq 0 ]; then
    bad "${f##*/} ran no case"
  fi
}

# The rules an agent follows are AGENTS.md (loaded every session) and the
# playbooks it names (read when a trigger fires). A check that asks "is this rule
# written down" reads both, as one file. A check about the loaded file itself
# (its links, its size, the Cursor copy) still reads $CANON.
PLAYBOOKS="$AGENTS_HOME/playbooks"
RULES="$VTMP/rules-all.md"
cat "$CANON" "$PLAYBOOKS"/*.md > "$RULES" 2>/dev/null || cp "$CANON" "$RULES" 2>/dev/null || : > "$RULES"

echo "== ~/.agents verify — $(date) =="
machine || echo "scope: repo (machine state is not checked)"

# --- core files ------------------------------------------------------------
echo "[core]"
# 600 KB with the match on line 1: grep -q would stop there and the writer would die.
if seq 1 100000 | has -x 1 && ! { seq 1 100000 | has -x absent; }; then
  ok "has reads its whole input: a long writer does not die of SIGPIPE under pipefail"
else
  bad "has failed on a long input: every piped check in this file is unreliable"
fi
[ -f "$CANON" ]  && ok "canonical $CANON" || bad "missing canonical $CANON"
[ -f "$SETUP" ]  && ok "SETUP.md" || bad "missing SETUP.md"
[ -x "$AGENTS_HOME/setup.sh" ] && ok "setup.sh executable" || bad "setup.sh missing or not executable"
[ -x "$AGENTS_HOME/verify.sh" ] && ok "verify.sh executable" || bad "verify.sh missing or not executable"
[ -x "$AGENTS_HOME/sync.sh" ] && ok "sync.sh executable (brain → github)" || bad "sync.sh missing or not executable"
if machine; then
if git -C "$AGENTS_HOME" rev-parse --git-dir >/dev/null 2>&1; then
  brain_root="$(realpath "$(git -C "$AGENTS_HOME" rev-parse --show-toplevel)")"
  [ "$brain_root" = "$(realpath "$AGENTS_HOME")" ] \
    && ok "brain path is repository root" || bad "brain is nested inside repo $brain_root"
  brain_branch="$(git -C "$AGENTS_HOME" branch --show-current)"
  [ "$brain_branch" = main ] && ok "brain branch is main" || bad "brain branch is ${brain_branch:-detached}, expected main"
  # shellcheck disable=SC1091
  source "$AGENTS_HOME/hooks/brain-remote.sh"
  if brain_remote_load "$AGENTS_HOME/BRAIN_REMOTE"; then
    ok "BRAIN_REMOTE lists ${#BRAIN_REMOTE_URLS[@]} origin URL(s)"
  else
    bad "BRAIN_REMOTE missing or empty"
  fi
  mapfile -t brain_fetch_urls < <(git -C "$AGENTS_HOME" remote get-url --all origin 2>/dev/null || true)
  mapfile -t brain_push_urls < <(git -C "$AGENTS_HOME" remote get-url --push --all origin 2>/dev/null || true)
  if [ "${#brain_fetch_urls[@]}" -eq 0 ]; then
    bad "brain repo has no origin fetch URL"
  else
    for brain_remote in "${brain_fetch_urls[@]}"; do
      if brain_remote_ok "$brain_remote"; then
        ok "brain repo fetch URL → $brain_remote"
      else
        bad "brain fetch URL is not in BRAIN_REMOTE → $brain_remote"
      fi
    done
  fi
  if [ "${#brain_push_urls[@]}" -eq 0 ]; then
    bad "brain repo has no origin push URL"
  else
    for brain_remote in "${brain_push_urls[@]}"; do
      if brain_remote_ok "$brain_remote"; then
        ok "brain repo push URL → $brain_remote"
      else
        bad "brain push URL is not in BRAIN_REMOTE → $brain_remote"
      fi
    done
  fi
  [ "$(git -C "$AGENTS_HOME" config --bool commit.gpgsign 2>/dev/null || true)" = true ] \
    && ok "brain commit.gpgsign=true" || bad "brain commit.gpgsign is not true"
  brain_head_sig="$(git -C "$AGENTS_HOME" show -s --format='%G?' HEAD 2>/dev/null || true)"
  case "$brain_head_sig" in
    G|U) ok "brain HEAD has a good signature (sig=$brain_head_sig)" ;;
    *) bad "brain HEAD signature is not good (sig=${brain_head_sig:-none})" ;;
  esac
  brain_unsigned=""
  while IFS= read -r brain_commit; do
    [ -n "$brain_commit" ] || continue
    brain_sig="$(git -C "$AGENTS_HOME" show -s --format='%G?' "$brain_commit")"
    case "$brain_sig" in G|U) ;; *) brain_unsigned="$brain_commit:$brain_sig"; break ;; esac
  done < <(git -C "$AGENTS_HOME" rev-list origin/main..main 2>/dev/null || true)
  [ -z "$brain_unsigned" ] && ok "all outgoing brain commits are signed" \
    || bad "unsigned/unverifiable outgoing brain commit $brain_unsigned"
  # Dirty/ahead is normal mid-edit (verify runs before the commit), so it is INFO, not a warning.
  brain_dirty="$(git -C "$AGENTS_HOME" status --porcelain)"
  brain_ahead="$(git -C "$AGENTS_HOME" log origin/main..main --oneline 2>/dev/null || true)"
  if [ -z "$brain_dirty" ] && [ -z "$brain_ahead" ]; then
    ok "brain repo clean + pushed"
  else
    info "brain repo not yet pushed ($(printf '%s' "$brain_dirty" | grep -c . || true) dirty, $(printf '%s' "$brain_ahead" | grep -c . || true) unpushed) — finish with: bash ~/.agents/sync.sh -m \"…\""
  fi
else
  bad "$AGENTS_HOME is not a git repo (brain must be versioned + pushed)"
fi
fi  # machine
[ -d "$TEMPLATE" ] && ok "project-template/" || bad "project-template/ missing"
for f in AGENTS.md session_compact.md docs/DECISIONS.md .gitignore; do
  [ -e "$TEMPLATE/$f" ] && ok "template $f" || bad "template missing $f"
done
if [ -e "$TEMPLATE/session_transcript.md" ]; then
  bad "template still ships session_transcript.md"
else
  ok "template does not ship session_transcript.md"
fi
# Presence on disk is not enough: project-template/.gitignore self-shadows its own
# session files (they ARE its ignore patterns), so an untracked template silently
# breaks every fresh clone — happened on the first migration to a new machine.
if git -C "$AGENTS_HOME" rev-parse --git-dir >/dev/null 2>&1; then
  for f in AGENTS.md session_compact.md docs/DECISIONS.md .gitignore; do
    if git -C "$AGENTS_HOME" ls-files --error-unmatch "project-template/$f" >/dev/null 2>&1; then
      ok "template $f tracked in git"
    else
      bad "template $f NOT tracked (gitignored by its own .gitignore — git add -f project-template/$f)"
    fi
  done
fi
[ -f "$AGENTS_HOME/permissions.json" ] && ok "permissions.json present" || bad "permissions.json missing"
PAPER_TPL="$AGENTS_HOME/paper-template"
if [ -d "$PAPER_TPL" ]; then
  for f in main.tex build.sh lean/lakefile.toml lean/lean-toolchain lean/Paper.lean lean/.gitignore lean/axiom-audit.sh; do
    [ -e "$PAPER_TPL/$f" ] && ok "paper-template $f" || bad "paper-template missing $f"
  done
  [ -x "$PAPER_TPL/build.sh" ] || note "paper-template/build.sh not executable"
  # No-references rule: the template must never grow a bibliography again.
  if grep -qE '\\(printbibliography|addbibresource|cite\{)|biblatex' "$PAPER_TPL/main.tex" || [ -e "$PAPER_TPL/refs.bib" ]; then
    bad "paper-template has bibliography machinery (papers must be reference-free)"
  else
    ok "paper-template reference-free"
  fi
  if grep -qE '^[[:space:]]*\[\[require\]\]' "$PAPER_TPL/lean/lakefile.toml" 2>/dev/null \
     || grep -qiE '^[[:space:]]*name[[:space:]]*=[[:space:]]*"mathlib"' "$PAPER_TPL/lean/lakefile.toml" 2>/dev/null; then
    bad "paper-template lakefile has a require / mathlib (template is core-Lean only)"
  else
    ok "paper-template lakefile has no mathlib"
  fi
  if grep -qE '^leanprover/lean4:v[0-9]+\.[0-9]+\.[0-9]+$' "$PAPER_TPL/lean/lean-toolchain" 2>/dev/null; then
    ok "lean-toolchain pinned to vX.Y.Z"
  else
    bad "lean-toolchain must be exact leanprover/lean4:vX.Y.Z (not stable/nightly)"
  fi
  if grep -qE '^[[:space:]]*(sorry|admit)\b' "$PAPER_TPL/lean/Paper.lean" 2>/dev/null; then
    bad "paper-template Paper.lean contains sorry (template must actually prove)"
  else
    ok "paper-template Paper.lean has no sorry"
  fi
  if grep -q 'lake build' "$PAPER_TPL/build.sh" && grep -q 'lean/' "$PAPER_TPL/build.sh"; then
    ok "paper-template build.sh gates lake on lean/"
  else
    bad "paper-template build.sh missing lake gate"
  fi
  if grep -q -- '--exclude-dir=.lake' "$PAPER_TPL/build.sh" \
     && grep -q 'lean/axiom-audit.sh' "$PAPER_TPL/build.sh" \
     && grep -q 'collectAxioms' "$PAPER_TPL/lean/axiom-audit.sh"; then
    ok "paper-template build.sh skips .lake/ and counts kernel-checked statements by axiom audit"
  else
    bad "paper-template build.sh greps .lake/ for sorry, or has no axiom audit"
  fi
  if grep -q 'digit-refuse.sh' "$PAPER_TPL/build.sh" \
    && [ -f "$PAPER_TPL/digit-refuse.cfg" ] \
    && [ -f "$PAPER_TPL/digit-refuse.deny" ]; then
    ok "paper-template build.sh runs digit-refuse"
  else
    bad "paper-template missing digit-refuse hook, cfg, or deny file"
  fi
  if grep -q 'scope=paper' "$PAPER_TPL/digit-refuse.cfg" \
    && ! grep -qE '^[^#]*[0-9]' "$PAPER_TPL/digit-refuse.deny"; then
    ok "paper-template digit-refuse defaults are paper scope and an empty cemetery"
  else
    bad "paper-template digit-refuse.cfg/deny drifted"
  fi
  if git -C "$AGENTS_HOME" rev-parse --git-dir >/dev/null 2>&1; then
    for f in lean/lakefile.toml lean/lean-toolchain lean/Paper.lean lean/.gitignore lean/axiom-audit.sh; do
      if git -C "$AGENTS_HOME" ls-files --error-unmatch "paper-template/$f" >/dev/null 2>&1; then
        ok "paper-template $f tracked in git"
      else
        bad "paper-template $f NOT tracked"
      fi
    done
  fi
else
  bad "paper-template/ missing (writepaper_project has no scaffold)"
fi
[ -f "$AGENTS_HOME/README.md" ] && ok "README.md present" || bad "README.md missing"
[ -f "$AGENTS_HOME/docs/DECISIONS.md" ] && ok "docs/DECISIONS.md (brain ADRs)" || bad "docs/DECISIONS.md missing"
for f in check-links.sh link-rules.sh preflight.sh fork-init.sh stranger-install-test.sh check-claude-memory.sh load-project-agents.sh gpg-signing-key.sh gpg-sign-check.sh checkpoint.sh notes-sync.sh rule-oracles.sh watch-stale.sh heredoc-rewrite.sh brain-sync.sh brain-remote.sh git-url.sh tool-path.sh verify-incoming.sh secret-scan.sh scheduler.sh install-elan.sh digit-refuse.sh digit-refuse-test.sh checkpoint-test.sh notes-sync-test.sh guards-test.sh config-test.sh trust-test.sh updater-test.sh platform.sh opencode-skill-list.sh; do
  [ -f "$HOOKS/$f" ] && ok "hooks/$f" || bad "hooks/$f missing"
  [ -x "$HOOKS/$f" ] || note "hooks/$f not executable"
  # A hook that does not parse is worse than a missing one: it fails halfway through.
  [ -f "$HOOKS/$f" ] && { bash -n "$HOOKS/$f" 2>/dev/null && ok "hooks/$f parses" || bad "hooks/$f SYNTAX ERROR"; }
done

echo "[digit-refuse]"
# The fixtures build real PDFs. setup.sh treats TeX as optional, so a machine
# without it skips them here. CI installs TeX, so a skip there is a failure:
# otherwise a broken runner image would turn the whole gate off unseen.
if ! command -v pdflatex >/dev/null 2>&1 || ! command -v pdftotext >/dev/null 2>&1; then
  if [ -n "${CI:-}" ]; then
    bad "digit-refuse fixtures cannot run in CI: pdflatex or pdftotext is missing"
  else
    info "digit-refuse fixtures skipped: pdflatex or pdftotext is not installed (writepaper_project needs both)"
  fi
elif [ -x "$HOOKS/digit-refuse-test.sh" ] && bash "$HOOKS/digit-refuse-test.sh" >"$VTMP/digit-refuse-test.out" 2>&1; then
  ok "digit-refuse fixtures"
else
  bad "digit-refuse fixtures failed: $(tail -n 3 "$VTMP/digit-refuse-test.out" 2>/dev/null | tr '\n' ' ')"
fi

# Every sync path must require a clean verification result. Scratch scripts let
# this test the gate without installing anything or contacting a remote.
echo "[sync.sh behaviour]"
fixture_env_on
# Two throwaway keys in a scratch keyring. K1 is a listed signer. K2 is not.
# Commits in these fixtures are signed for real, so the gates run for real.
_gh="$VTMP/gnupg-fixture"
_k1=""
_k2=""
if command -v gpg >/dev/null 2>&1; then
  mkdir -m 700 "$_gh"
  for _u in one two; do
    GNUPGHOME="$_gh" gpg --batch --quiet --pinentry-mode loopback --passphrase '' \
      --quick-generate-key "fixture-$_u <$_u@fixture.invalid>" ed25519 sign never >/dev/null 2>&1 || true
  done
  _k1="$(GNUPGHOME="$_gh" gpg --batch --list-keys --with-colons one@fixture.invalid 2>/dev/null | awk -F: '$1 == "fpr" { print $10; exit }')"
  _k2="$(GNUPGHOME="$_gh" gpg --batch --list-keys --with-colons two@fixture.invalid 2>/dev/null | awk -F: '$1 == "fpr" { print $10; exit }')"
  printf '%s\n' "# fixture signer" "$_k1" > "$VTMP/brain-signers"
  GNUPGHOME="$_gh" gpg --batch --armor --export "$_k2" > "$VTMP/web-flow-fixture.asc" 2>/dev/null || true
fi
# _fx_commit REPO KEY|- MESSAGE [FILE]  — one commit, signed by KEY or unsigned.
_fx_commit() {
  local repo="$1" key="$2" message="$3" file="${4:-f-$RANDOM.txt}"
  printf '%s\n' "$message" >> "$repo/$file"
  git -C "$repo" add -- "$file"
  if [ "$key" = "-" ]; then
    git -C "$repo" commit -q -m "$message"
  else
    GNUPGHOME="$_gh" git -C "$repo" -c user.signingkey="$key" commit -q -S -m "$message"
  fi
}
if [ -x "$AGENTS_HOME/sync.sh" ] && [ -n "$_k1" ] && [ -n "$_k2" ]; then
  _syncsrc="$AGENTS_HOME/sync.sh"
  _syncroot="$(mktemp -d -p "$VTMP")"
  _syncbare="$_syncroot/origin.git"
  _syncseed="$_syncroot/seed"
  _synctmp="$_syncroot/brain"
  git init -q --bare -b main "$_syncbare"
  git init -q -b main "$_syncseed"
  git -C "$_syncseed" remote add origin "$_syncbare"
  _fx_commit "$_syncseed" "$_k1" seed base.txt
  git -C "$_syncseed" push -q origin main
  git clone -q "$_syncbare" "$_synctmp"
  # The stubs below stand in for the brain's own scripts. They are not content.
  printf '%s\n' BRAIN_REMOTE verify.sh setup.sh setup-was-run nested > "$_synctmp/.git/info/exclude"
  printf '%s\n' "$_syncbare" > "$_synctmp/BRAIN_REMOTE"
  _sync() {
    _rc=0
    AGENTS_HOME="$_synctmp" AGENTS_UPDATE_LOCK_HELD=1 GNUPGHOME="$_gh" \
      BRAIN_SIGNERS_FILE="$VTMP/brain-signers" bash "$_syncsrc" "$@" >"$VTMP/sync.out" 2>&1 || _rc=$?
  }

  printf '#!/bin/sh\necho "== FAIL (fail>=1, warnings=0) =="\nexit 1\n' > "$_synctmp/verify.sh"
  chmod +x "$_synctmp/verify.sh"
  _sync --no-setup
  [ "$_rc" -ne 0 ] && grep -q 'verify.sh FAILED' "$VTMP/sync.out" \
    && ok "--no-setup still refuses failed verify.sh" \
    || bad "sync.sh --no-setup bypassed failed verification (exit $_rc)"

  printf '#!/bin/sh\necho "== PASS (warnings=1) =="\nexit 0\n' > "$_synctmp/setup.sh"
  chmod +x "$_synctmp/setup.sh"
  _sync
  [ "$_rc" -ne 0 ] && grep -q 'did not report PASS with warnings=0' "$VTMP/sync.out" \
    && ok "refuses PASS with warnings even when setup exits zero" \
    || bad "sync.sh accepted PASS with warnings (exit $_rc)"

  printf '#!/bin/sh\necho "== PASS (warnings=0) =="\n' > "$_synctmp/verify.sh"
  printf '#!/bin/sh\ntouch "$AGENTS_HOME/setup-was-run"\necho "== PASS (warnings=0) =="\n' > "$_synctmp/setup.sh"
  chmod +x "$_synctmp/verify.sh" "$_synctmp/setup.sh"
  printf 'dirty\n' > "$_synctmp/work.txt"
  _before="$(git -C "$_synctmp" rev-parse HEAD)"
  _sync --dry-run
  [ "$_rc" -eq 0 ] && [ ! -e "$_synctmp/setup-was-run" ] \
    && [ "$(git -C "$_synctmp" rev-parse HEAD)" = "$_before" ] \
    && [ -z "$(git -C "$_synctmp" diff --cached --name-only)" ] \
    && ok "--dry-run is check-only and does not run setup.sh" \
    || bad "sync.sh --dry-run changed installation state (exit $_rc)"

  # A token in the tree stops the commit. The fake one is assembled here so
  # this file never holds a matching string.
  printf 'token = "ghp_%s"\n' "$(printf 'aB3%.0s' 1 2 3 4 5 6 7 8 9 10 11 12)" > "$_synctmp/leak.py"
  _sync --no-setup -m leak
  [ "$_rc" -ne 0 ] && grep -q 'leak.py:1: github-token' "$VTMP/sync.out" \
    && [ "$(git -C "$_synctmp" rev-parse HEAD)" = "$_before" ] \
    && ok "refuses to commit a secret-shaped string" \
    || bad "sync.sh would have published a token (exit $_rc)"
  rm -f "$_synctmp/leak.py"

  # The whole path once: signed commit, outgoing check, push.
  git -C "$_synctmp" config user.signingkey "$_k1"
  _sync --no-setup -m "fixture commit"
  [ "$_rc" -eq 0 ] \
    && [ "$(git -C "$_syncbare" log -1 --format=%s main)" = "fixture commit" ] \
    && [ "$(GNUPGHOME="$_gh" git -C "$_synctmp" log -1 --format='%G?')" = "G" ] \
    && ok "commits signed, checks the outgoing signature, and pushes" \
    || bad "sync.sh did not commit and push (exit $_rc)"

  # The person gate. A change to who the brain trusts is published by a person at
  # a terminal. An agent's run has none: setsid gives this run no terminal, so the
  # case reads the same whether a person or CI started verify.sh. script(1) gives
  # the other run a terminal of its own and types the answer into it.
  _sync_notty() {
    _rc=0
    AGENTS_HOME="$_synctmp" AGENTS_UPDATE_LOCK_HELD=1 GNUPGHOME="$_gh" \
      BRAIN_SIGNERS_FILE="$VTMP/brain-signers" setsid -w bash "$_syncsrc" "$@" >"$VTMP/sync.out" 2>&1 || _rc=$?
  }
  # A CI runner has no TERM. A pager on such a terminal prints "Press RETURN to
  # continue" and waits: CI run 46454154054 sat in sync.sh's `git log` until its
  # 15-minute limit, and a machine with TERM set never showed it. So the typed
  # run has no TERM, its pager leaves a mark, and a run that waits ends as a
  # failure after two minutes.
  printf '#!/bin/sh\n: > "%s"\nexec cat\n' "$VTMP/pager-was-run" > "$VTMP/pager-mark.sh"
  chmod +x "$VTMP/pager-mark.sh"
  _sync_typed() {  # _sync_typed ANSWER ARGS...
    local _answer="$1"
    shift
    _rc=0
    AGENTS_HOME="$_synctmp" AGENTS_UPDATE_LOCK_HELD=1 GNUPGHOME="$_gh" BRAIN_SIGNERS_FILE="$VTMP/brain-signers" \
      PAGER="$VTMP/pager-mark.sh" env -u TERM -u GIT_PAGER timeout -k 5 120 \
      script -qec "bash $(printf '%q ' "$_syncsrc" "$@")" /dev/null <<<"$_answer" >"$VTMP/sync.out" 2>&1 || _rc=$?
  }
  if command -v setsid >/dev/null 2>&1 && command -v script >/dev/null 2>&1; then
    _before="$(git -C "$_synctmp" rev-parse HEAD)"
    _obefore="$(git -C "$_syncbare" rev-parse main)"
    printf '%s\n' "$_k1" > "$_synctmp/BRAIN_SIGNERS"
    _sync_notty --no-setup -m "add a signer"
    _pg_a="$_rc"
    _pg_a_ok=0
    grep -q 'person-gate: held' "$VTMP/sync.out" && grep -q 'BRAIN_SIGNERS' "$VTMP/sync.out" \
      && [ "$(git -C "$_synctmp" rev-parse HEAD)" = "$_before" ] && _pg_a_ok=1
    # An answer on stdin is not an answer: the gate reads the terminal.
    _rc=0
    printf 'change trust\n' | AGENTS_HOME="$_synctmp" AGENTS_UPDATE_LOCK_HELD=1 GNUPGHOME="$_gh" \
      BRAIN_SIGNERS_FILE="$VTMP/brain-signers" setsid -w bash "$_syncsrc" --no-setup -m "add a signer" >"$VTMP/sync.out" 2>&1 || _rc=$?
    if [ "$_pg_a" -ne 0 ] && [ "$_pg_a_ok" = 1 ] && [ "$_rc" -ne 0 ] \
       && [ "$(git -C "$_synctmp" rev-parse HEAD)" = "$_before" ] \
       && [ "$(git -C "$_syncbare" rev-parse main)" = "$_obefore" ]; then
      ok "person gate: a run with no terminal does not commit or push a changed BRAIN_SIGNERS, and a piped answer does not count"
    else
      bad "person gate: a changed BRAIN_SIGNERS was committed or pushed with no person at a terminal (exit $_pg_a, piped $_rc)"
    fi
    _sync_typed "yes" --no-setup -m "add a signer"
    if [ "$_rc" -ne 0 ] && [ "$(git -C "$_syncbare" rev-parse main)" = "$_obefore" ]; then
      ok "person gate: an answer other than the two words holds the run"
    else
      bad "person gate: a wrong answer let the change through (exit $_rc)"
    fi
    _sync_typed "change trust" --no-setup -m "add a signer"
    if [ "$_rc" -eq 0 ] && [ "$(git -C "$_syncbare" log -1 --format=%s main)" = "add a signer" ] \
       && git -C "$_syncbare" cat-file -e main:BRAIN_SIGNERS 2>/dev/null; then
      ok "person gate: the two words typed at a terminal publish the change"
    else
      bad "person gate: a person at a terminal could not publish a trust change (exit $_rc)"
    fi
    # That run printed its "committed" and "pushed" lines to a terminal.
    if [ ! -e "$VTMP/pager-was-run" ]; then
      ok "sync.sh at a terminal starts no pager"
    else
      bad "sync.sh started a pager at a terminal: with no TERM it waits for RETURN, and CI stops at its time limit"
    fi
    # A commit made by hand and handed to sync.sh for the push is held the same way.
    _obefore="$(git -C "$_syncbare" rev-parse main)"
    _fx_commit "$_synctmp" "$_k1" "$_k2" BRAIN_SIGNERS
    _sync_notty --no-setup
    if [ "$_rc" -ne 0 ] && grep -q 'person-gate: held' "$VTMP/sync.out" \
       && [ "$(git -C "$_syncbare" rev-parse main)" = "$_obefore" ]; then
      ok "person gate: a trust change already committed by hand is not pushed without a person"
    else
      bad "person gate: sync.sh pushed a hand-made commit that changes BRAIN_SIGNERS (exit $_rc)"
    fi
    git -C "$_synctmp" reset -q --hard "$_obefore"
    # A trust file edited while the run works (here: by the check itself) is not pushed.
    printf '#!/bin/sh\nprintf "%%s\\n" intruder >> "$AGENTS_HOME/BRAIN_SIGNERS"\necho "== PASS (warnings=0) =="\n' > "$_synctmp/verify.sh"
    printf 'unrelated\n' > "$_synctmp/work2.txt"
    _sync_notty --no-setup -m "unrelated work"
    if [ "$_rc" -ne 0 ] && grep -q 'changed while this run was working' "$VTMP/sync.out" \
       && [ "$(git -C "$_syncbare" rev-parse main)" = "$_obefore" ]; then
      ok "person gate: a trust file changed during the run is not pushed"
    else
      bad "person gate: a trust file changed during the run reached origin (exit $_rc)"
    fi
    git -C "$_synctmp" reset -q --hard "$_obefore"
    rm -f "$_synctmp/work2.txt"
    printf '#!/bin/sh\necho "== PASS (warnings=0) =="\n' > "$_synctmp/verify.sh"
    printf 'dry\n' >> "$_synctmp/BRAIN_SIGNERS"
    _sync_notty --dry-run
    if [ "$_rc" -eq 0 ] && grep -q 'a real run stops here until a person' "$VTMP/sync.out"; then
      ok "person gate: --dry-run says what a real run would hold, and asks nobody"
    else
      bad "person gate: --dry-run did not report the held trust change (exit $_rc)"
    fi
    git -C "$_synctmp" checkout -q -- BRAIN_SIGNERS
  else
    bad "person gate: setsid and script are needed for its fixtures (util-linux)"
  fi

  # origin moved while this checkout was clean: take it, then report in sync.
  git -C "$_syncseed" pull -q origin main
  _fx_commit "$_syncseed" "$_k1" "from the other machine"
  git -C "$_syncseed" push -q origin main
  _sync --no-setup
  [ "$_rc" -eq 0 ] && grep -q 'took     1 commit' "$VTMP/sync.out" \
    && [ "$(git -C "$_synctmp" rev-parse HEAD)" = "$(git -C "$_syncbare" rev-parse main)" ] \
    && ok "behind and clean fast-forwards before it reports in sync" \
    || bad "sync.sh called a behind checkout in sync (exit $_rc)"

  # origin moved with a commit nobody listed signed: not taken.
  _fx_commit "$_syncseed" - "unsigned push"
  git -C "$_syncseed" push -q origin main
  _before="$(git -C "$_synctmp" rev-parse HEAD)"
  _sync --no-setup
  [ "$_rc" -ne 0 ] && grep -q 'not signed by a listed key' "$VTMP/sync.out" \
    && [ "$(git -C "$_synctmp" rev-parse HEAD)" = "$_before" ] \
    && ok "refuses to fast-forward over an unsigned incoming commit" \
    || bad "sync.sh took an unsigned incoming commit (exit $_rc)"

  # Signed again on top. Local edits that overlap the incoming file stop the run.
  _fx_commit "$_syncseed" "$_k1" "signed on top" base.txt
  git -C "$_syncseed" push -q origin main
  git -C "$_synctmp" reset -q --hard "$(git -C "$_syncbare" rev-parse main~1)"
  printf 'local edit\n' >> "$_synctmp/base.txt"
  _before="$(git -C "$_synctmp" rev-parse HEAD)"
  _sync --no-setup
  [ "$_rc" -ne 0 ] && grep -q 'overlaps local edits' "$VTMP/sync.out" \
    && [ "$(git -C "$_synctmp" rev-parse HEAD)" = "$_before" ] \
    && grep -q 'local edit' "$_synctmp/base.txt" \
    && ok "behind with an overlapping edit stops and keeps the edit" \
    || bad "sync.sh mishandled an overlapping edit (exit $_rc)"
  git -C "$_synctmp" checkout -q -- base.txt

  # A local commit plus a remote commit is a divergence. Nothing is installed.
  _fx_commit "$_synctmp" "$_k1" "local only"
  rm -f "$_synctmp/setup-was-run"
  _sync
  [ "$_rc" -ne 0 ] && grep -q 'diverged from origin/main' "$VTMP/sync.out" \
    && [ ! -e "$_synctmp/setup-was-run" ] \
    && ok "diverged stops before setup runs" \
    || bad "sync.sh ran setup on a diverged brain (exit $_rc)"
  git -C "$_synctmp" reset -q --hard "$(git -C "$_syncbare" rev-parse main)"

  git -C "$_synctmp" config remote.origin.pushurl https://example.invalid/not-1config.git
  _sync --no-setup
  [ "$_rc" -ne 0 ] && grep -q 'unexpected origin push URL' "$VTMP/sync.out" \
    && ok "refuses an unexpected origin pushurl" \
    || bad "sync.sh accepted an unexpected origin pushurl"
  git -C "$_synctmp" config --unset-all remote.origin.pushurl

  git -C "$_synctmp" remote set-url origin https://example.invalid/not-1config.git
  _sync --no-setup
  [ "$_rc" -ne 0 ] && grep -q 'unexpected origin fetch URL' "$VTMP/sync.out" \
    && ok "refuses an unexpected origin fetch URL" \
    || bad "sync.sh accepted an unexpected origin fetch URL"
  git -C "$_synctmp" remote set-url origin "$_syncbare"

  git -C "$_synctmp" symbolic-ref HEAD refs/heads/not-main
  _sync --no-setup
  [ "$_rc" -ne 0 ] && grep -q "brain sync requires main" "$VTMP/sync.out" \
    && ok "refuses to sync from a branch other than main" \
    || bad "sync.sh accepted a non-main branch"
  git -C "$_synctmp" symbolic-ref HEAD refs/heads/main

  mkdir "$_synctmp/nested"
  _rc=0; AGENTS_HOME="$_synctmp/nested" AGENTS_UPDATE_LOCK_HELD=1 bash "$_syncsrc" --no-setup >/dev/null 2>&1 || _rc=$?
  [ "$_rc" -ne 0 ] && ok "refuses an AGENTS_HOME nested inside another repo" \
                    || bad "sync.sh accepted a nested repo path"
elif [ -x "$AGENTS_HOME/sync.sh" ]; then
  bad "gpg could not make the fixture keys — sync.sh behaviour not exercised"
else
  bad "sync.sh unavailable for behaviour checks"
fi
if grep -q 'SETUP_STRICT' "$AGENTS_HOME/setup.sh"; then
  bad "setup.sh still has a lenient SETUP_STRICT path"
else
  ok "setup.sh has no lenient verification path"
fi

# checkpoint.sh behaviour, not just presence. The failure that matters is the one that
# publishes something, so the two refusals are exercised for real against a scratch dir.
echo "[checkpoint.sh behaviour]"
_notes_pin=""
_notes_real="$(getent passwd "$(id -un)" | awk -F: '{print $6; exit}')/.local/share/machine-notes"
if [ -d "$_notes_real/.git" ]; then
  _notes_pin="$(git -C "$_notes_real" rev-parse HEAD 2>/dev/null || true)"
fi
if [ -x "$HOOKS/checkpoint.sh" ]; then
  _cptmp="$(mktemp -d -p "$VTMP")"
  # This file runs under `set -e`, and checkpoint.sh exits nonzero BY DESIGN on every
  # refusal. Capture the code with `|| rc=$?` -- a bare call aborts verify.sh mid-section.
  _rc=0; bash "$HOOKS/checkpoint.sh" "$_cptmp" >/dev/null 2>&1 || _rc=$?
  [ "$_rc" -eq 10 ] && ok "refuses a non-repo (exit 10, no git init)" \
                    || bad "checkpoint.sh did not refuse a non-repo (exit $_rc, wanted 10)"
  # The checkout the script lives in is the brain. A scratch copy stands in for it.
  _cpself="$(mktemp -d -p "$VTMP")"
  mkdir -p "$_cpself/hooks"
  cp "$HOOKS/checkpoint.sh" "$HOOKS/git-url.sh" "$HOOKS/brain-remote.sh" "$HOOKS/secret-scan.sh" "$_cpself/hooks/"
  git init -q "$_cpself"
  _rc=0; bash "$_cpself/hooks/checkpoint.sh" "$_cpself" >/dev/null 2>&1 || _rc=$?
  [ "$_rc" -eq 22 ] && [ -z "$(git -C "$_cpself" rev-list --all 2>/dev/null)" ] \
    && ok "refuses the checkout it lives in, before any git command (exit 22)" \
    || bad "checkpoint.sh did not refuse the brain checkout (exit $_rc, wanted 22)"
  rm -rf "$_cpself"
  _brainfake="$(mktemp -d -p "$VTMP")"
  git init -q "$_brainfake"
  printf 'https://example.test/brain.git\n' > "$_brainfake/BRAIN_REMOTE"
  : > "$_brainfake/setup.sh"
  : > "$_brainfake/verify.sh"
  git -C "$_brainfake" remote add origin 'https://example.test/brain.git'
  _rc=0; bash "$HOOKS/checkpoint.sh" "$_brainfake" >/dev/null 2>&1 || _rc=$?
  [ "$_rc" -eq 22 ] && ok "refuses a worktree whose origin is listed in BRAIN_REMOTE (exit 22)" \
                    || bad "checkpoint.sh did not refuse a brain-marked worktree (exit $_rc, wanted 22)"
  rm -rf "$_brainfake"
  [ -d "$_cptmp/.git" ] && bad "checkpoint.sh CREATED a repo — must never do that" \
                        || ok "left the non-repo alone"
  git -C "$_cptmp" init -q 2>/dev/null || true
  printf 'secret\n' > "$_cptmp/session_transcript.md"
  _rc=0; bash "$HOOKS/checkpoint.sh" "$_cptmp" >/dev/null 2>&1 || _rc=$?
  [ "$_rc" -eq 20 ] && ok "refuses to commit an unignored session_transcript.md (exit 20)" \
                    || bad "checkpoint.sh would have published the transcript (exit $_rc, wanted 20)"
  rm -rf "$_cptmp"
  _ex="$(mktemp -d -p "$VTMP")"
  git init -q "$_ex"
  mkdir -p "$_ex/explain"
  printf 'x\n' > "$_ex/explain/brief.md"
  _rc=0; bash "$HOOKS/checkpoint.sh" "$_ex" >/dev/null 2>&1 || _rc=$?
  [ "$_rc" -eq 20 ] && ok "refuses to commit an unignored explain/ (exit 20)" \
                    || bad "checkpoint.sh would have published explain/ (exit $_rc, wanted 20)"
  rm -rf "$_ex"

  # A checkpoint is not the first to add a secret-named file, an oversized file,
  # or a token. A sample file, and a file the user already tracks, are fine.
  _sec="$(mktemp -d -p "$VTMP")"
  git init -q "$_sec"
  printf 'session_compact.md\n' > "$_sec/.gitignore"
  echo code > "$_sec/a.txt"
  git -C "$_sec" add -A && git -C "$_sec" commit -qm base
  echo 'KEY=value' > "$_sec/.env"
  _rc=0; bash "$HOOKS/checkpoint.sh" "$_sec" >"$VTMP/cp-sec.out" 2>&1 || _rc=$?
  [ "$_rc" -eq 20 ] && grep -qF '.env (the name says secret)' "$VTMP/cp-sec.out" \
    && [ "$(git -C "$_sec" rev-list --count HEAD)" -eq 1 ] \
    && ok "refuses to be the first to add an untracked .env (exit 20)" \
    || bad "checkpoint.sh would have added an untracked .env (exit $_rc, wanted 20)"
  git -C "$_sec" add -f .env && git -C "$_sec" commit -qm "tracked on purpose"
  echo 'KEY=other' > "$_sec/.env"
  echo 'KEY=' > "$_sec/.env.example"
  _rc=0; bash "$HOOKS/checkpoint.sh" "$_sec" >/dev/null 2>&1 || _rc=$?
  [ "$_rc" -eq 12 ] && [ "$(git -C "$_sec" rev-list --count HEAD)" -eq 3 ] \
    && ok "a tracked .env and a new .env.example stay the user's call (exit 12)" \
    || bad "checkpoint.sh refused a tracked .env or a sample file (exit $_rc, wanted 12)"
  head -c 2097152 /dev/zero > "$_sec/big.bin"
  _rc=0; CHECKPOINT_MAX_FILE_MB=1 bash "$HOOKS/checkpoint.sh" "$_sec" >"$VTMP/cp-sec.out" 2>&1 || _rc=$?
  [ "$_rc" -eq 20 ] && grep -q 'big.bin (2 MB, over the 1 MB cap)' "$VTMP/cp-sec.out" \
    && ok "refuses an untracked file over the size cap (exit 20)" \
    || bad "checkpoint.sh would have added an oversized file (exit $_rc, wanted 20)"
  rm -f "$_sec/big.bin"
  # The fake token is assembled here so this file never holds a matching string.
  _faketok="ghp_$(printf 'aB3%.0s' 1 2 3 4 5 6 7 8 9 10 11 12)"
  printf 'token = "%s"\n' "$_faketok" > "$_sec/cfg.py"
  _rc=0; bash "$HOOKS/checkpoint.sh" "$_sec" >"$VTMP/cp-sec.out" 2>&1 || _rc=$?
  [ "$_rc" -eq 20 ] && grep -q 'cfg.py:1: github-token' "$VTMP/cp-sec.out" \
    && ! grep -qF "$_faketok" "$VTMP/cp-sec.out" \
    && ok "refuses a token-shaped string and does not print it (exit 20)" \
    || bad "checkpoint.sh would have committed a token (exit $_rc, wanted 20)"
  printf 'token = "%s"  # gitleaks:allow\n' "$_faketok" > "$_sec/cfg.py"
  _rc=0; bash "$HOOKS/checkpoint.sh" "$_sec" >/dev/null 2>&1 || _rc=$?
  [ "$_rc" -eq 12 ] && ok "a line marked gitleaks:allow is a fixture, not a leak (exit 12)" \
                    || bad "checkpoint.sh refused a marked fixture line (exit $_rc, wanted 12)"

  # A clean tree with commits that never left the machine is the state where the
  # backup is most needed, and the early "nothing to commit" exit used to skip the
  # push entirely. Exercised against a real bare remote, not mocked.
  _cpwork="$(mktemp -d -p "$VTMP")"; _cpremote="$(mktemp -d -p "$VTMP")"
  git init -q --bare "$_cpremote/remote.git"
  git init -q "$_cpwork"
  git -C "$_cpwork" config user.email verify@local
  git -C "$_cpwork" config user.name verify
  git -C "$_cpwork" config commit.gpgsign false
  printf 'session_compact.md\nsession_transcript.md\n' > "$_cpwork/.gitignore"
  echo one > "$_cpwork/a.txt"
  git -C "$_cpwork" add -A && git -C "$_cpwork" commit -qm one
  git -C "$_cpwork" remote add origin "$_cpremote/remote.git"
  _br="$(git -C "$_cpwork" rev-parse --abbrev-ref HEAD)"
  git -C "$_cpwork" push -qu origin "$_br" 2>/dev/null
  echo two > "$_cpwork/b.txt"
  git -C "$_cpwork" add -A && git -C "$_cpwork" commit -qm two
  _rc=0; bash "$HOOKS/checkpoint.sh" "$_cpwork" >/dev/null 2>&1 || _rc=$?
  _remote_count="$(git -C "$_cpremote/remote.git" rev-list --count HEAD 2>/dev/null || echo 0)"
  [ "$_rc" -eq 0 ] && [ "$_remote_count" -eq 2 ] \
    && ok "pushes commits that a clean tree would otherwise strand (exit 0)" \
    || bad "checkpoint.sh left unpushed commits on a clean tree (exit $_rc, remote has $_remote_count)"
  # and with nothing unpushed either, it must still be a no-op
  _rc=0; bash "$HOOKS/checkpoint.sh" "$_cpwork" >/dev/null 2>&1 || _rc=$?
  [ "$_rc" -eq 3 ] && ok "clean with no locally unpushed commit is a no-op (exit 3)" \
                   || bad "checkpoint.sh did not no-op with no locally unpushed commit (exit $_rc)"

  # Remote moved after our last fetch. Dry-run must not take it. A real run
  # fast-forwards, then a diverged pair merges, and a same-line edit exits 24.
  _cp_id() {
    git -C "$1" config user.email verify@local
    git -C "$1" config user.name verify
    git -C "$1" config commit.gpgsign false
  }
  _cpother="$(mktemp -d -p "$VTMP")"
  git clone -q "$_cpremote/remote.git" "$_cpother"
  _cp_id "$_cpother"
  echo three > "$_cpother/c.txt"
  git -C "$_cpother" add c.txt && git -C "$_cpother" commit -qm three
  git -C "$_cpother" push -q
  _before="$(git -C "$_cpwork" rev-parse HEAD)"
  _rc=0; bash "$HOOKS/checkpoint.sh" "$_cpwork" --dry-run >/dev/null 2>&1 || _rc=$?
  if [ "$_rc" -eq 3 ] && [ "$(git -C "$_cpwork" rev-parse HEAD)" = "$_before" ]; then
    ok "dry-run does not fetch or fast-forward"
  else
    bad "dry-run moved HEAD or exited $_rc"
  fi
  _rc=0; bash "$HOOKS/checkpoint.sh" "$_cpwork" >"$VTMP/cp-ff.out" 2>&1 || _rc=$?
  if [ "$_rc" -eq 0 ] && git -C "$_cpwork" cat-file -e HEAD:c.txt 2>/dev/null \
     && grep -q 'fast-forwarded' "$VTMP/cp-ff.out"; then
    ok "fast-forwards when the remote is ahead (exit 0)"
  else
    bad "checkpoint.sh did not fast-forward (exit $_rc)"
  fi
  echo local > "$_cpwork/b.txt"
  git -C "$_cpwork" add b.txt && git -C "$_cpwork" commit -qm local
  echo remote > "$_cpother/d.txt"
  git -C "$_cpother" add d.txt && git -C "$_cpother" commit -qm remote
  git -C "$_cpother" push -q
  _rc=0; bash "$HOOKS/checkpoint.sh" "$_cpwork" -m div >/dev/null 2>&1 || _rc=$?
  if [ "$_rc" -eq 0 ] \
     && git -C "$_cpremote/remote.git" cat-file -e HEAD:b.txt 2>/dev/null \
     && git -C "$_cpremote/remote.git" cat-file -e HEAD:d.txt 2>/dev/null; then
    ok "merges diverged commits and pushes both sides (exit 0)"
  else
    bad "diverged merge did not push both sides (exit $_rc)"
  fi
  echo L > "$_cpwork/a.txt"
  git -C "$_cpwork" add a.txt && git -C "$_cpwork" commit -qm Lside
  git -C "$_cpother" fetch -q
  git -C "$_cpother" merge -q --ff-only '@{upstream}'
  echo R > "$_cpother/a.txt"
  git -C "$_cpother" add a.txt && git -C "$_cpother" commit -qm Rside
  git -C "$_cpother" push -q
  _local="$(git -C "$_cpwork" rev-parse HEAD)"
  _rc=0; bash "$HOOKS/checkpoint.sh" "$_cpwork" -m boom >"$VTMP/cp-boom.out" 2>&1 || _rc=$?
  if [ "$_rc" -eq 24 ] && [ "$(git -C "$_cpwork" rev-parse HEAD)" = "$_local" ] \
     && ! grep -q '<<<<<<' "$_cpwork/a.txt" \
     && ! git -C "$_cpremote/remote.git" log --format='%s' | has -x Lside; then
    ok "merge conflict aborts and does not push (exit 24)"
  else
    bad "conflict was forced or left markers (exit $_rc)"
  fi
  _cpdirty="$(mktemp -d -p "$VTMP")"
  git clone -q "$_cpremote/remote.git" "$_cpdirty"
  _cp_id "$_cpdirty"
  echo e > "$_cpother/e.txt"
  git -C "$_cpother" add e.txt && git -C "$_cpother" commit -qm e
  git -C "$_cpother" push -q
  echo f > "$_cpdirty/f.txt"
  _rc=0; bash "$HOOKS/checkpoint.sh" "$_cpdirty" -m dirty >/dev/null 2>&1 || _rc=$?
  if [ "$_rc" -eq 0 ] \
     && git -C "$_cpremote/remote.git" cat-file -e HEAD:e.txt 2>/dev/null \
     && git -C "$_cpremote/remote.git" cat-file -e HEAD:f.txt 2>/dev/null; then
    ok "fast-forwards over a non-overlapping dirty tree, then pushes it"
  else
    bad "dirty plus remote-only commit failed (exit $_rc)"
  fi
  _cpbad="$(mktemp -d -p "$VTMP")"
  git init -q "$_cpbad"
  _cp_id "$_cpbad"
  printf 'session_compact.md\n' > "$_cpbad/.gitignore"
  echo x > "$_cpbad/a.txt"
  git -C "$_cpbad" add -A && git -C "$_cpbad" commit -qm x
  git -C "$_cpbad" remote add origin "$_cpremote/missing.git"
  echo y >> "$_cpbad/a.txt"
  _rc=0; bash "$HOOKS/checkpoint.sh" "$_cpbad" -m miss >/dev/null 2>&1 || _rc=$?
  [ "$_rc" -eq 13 ] && ok "fetch failure commits local work and does not push (exit 13)" \
                    || bad "unreachable fetch (exit $_rc, wanted 13)"
  rm -rf "$_cpwork" "$_cpremote" "$_cpother" "$_cpdirty" "$_cpbad"

  # Foreign checkout. insteadOf keeps every probe on a local bare repo.
  _fx_id() {
    git -C "$1" config user.email verify@local
    git -C "$1" config user.name verify
    git -C "$1" config commit.gpgsign false
  }
  _fxbare="$(mktemp -d -p "$VTMP")"
  git init -q --bare "$_fxbare/remote.git"
  _fxwork="$(mktemp -d -p "$VTMP")"
  git init -q "$_fxwork"
  _fx_id "$_fxwork"
  git -C "$_fxwork" config url."$_fxbare/remote.git".insteadOf "git@github.com:fixture-owner/omalauncher.git"
  echo tracked > "$_fxwork/tracked.txt"
  git -C "$_fxwork" add tracked.txt && git -C "$_fxwork" commit -qm tracked
  git -C "$_fxwork" remote add origin "git@github.com:fixture-owner/omalauncher.git"
  echo more >> "$_fxwork/tracked.txt"
  echo notes > "$_fxwork/AGENTS.md"
  mkdir -p "$_fxwork/docs"
  echo adr > "$_fxwork/docs/DECISIONS.md"
  echo secret > "$_fxwork/session_compact.md"
  _rc=0; bash "$HOOKS/checkpoint.sh" "$_fxwork" -m fx >/dev/null 2>&1 || _rc=$?
  _names="$(git -C "$_fxwork" show --name-only --format= HEAD)"
  _bare_n="$(git -C "$_fxbare/remote.git" rev-list --count HEAD 2>/dev/null || echo 0)"
  if [ "$_rc" -eq 0 ] && [ "$_bare_n" -eq 2 ] \
     && printf '%s\n' "$_names" | has -x tracked.txt \
     && ! printf '%s\n' "$_names" | has -x AGENTS.md \
     && grep -qx '/AGENTS.md' "$_fxwork/.git/info/exclude" \
     && grep -qx '/docs/DECISIONS.md' "$_fxwork/.git/info/exclude" \
     && grep -qx '/notes.allow' "$_fxwork/.git/info/exclude" \
     && grep -qx '/explain/' "$_fxwork/.git/info/exclude"; then
    ok "foreign fork commits the tracked fix and not our notes"
  else
    bad "foreign fork leaked notes or did not push (exit $_rc, bare $_bare_n)"
  fi

  _outbare="$(mktemp -d -p "$VTMP")"
  git init -q --bare "$_outbare/remote.git"
  _outwork="$(mktemp -d -p "$VTMP")"
  git init -q "$_outwork"
  _fx_id "$_outwork"
  git -C "$_outwork" config url."$_outbare/remote.git".insteadOf "https://github.com/fixture-parent/omalauncher.git"
  echo code > "$_outwork/code.txt"
  git -C "$_outwork" add code.txt && git -C "$_outwork" commit -qm code
  git -C "$_outwork" remote add origin "https://github.com/fixture-parent/omalauncher.git"
  echo more >> "$_outwork/code.txt"
  echo notes > "$_outwork/AGENTS.md"
  _rc=0; bash "$HOOKS/checkpoint.sh" "$_outwork" -m out >/dev/null 2>&1 || _rc=$?
  _out_n="$(git -C "$_outbare/remote.git" rev-list --count HEAD 2>/dev/null || echo 0)"
  _out_names="$(git -C "$_outwork" show --name-only --format= HEAD)"
  if [ "$_rc" -eq 14 ] && [ "$_out_n" -eq 0 ] \
     && printf '%s\n' "$_out_names" | has -x code.txt \
     && ! printf '%s\n' "$_out_names" | has -x AGENTS.md; then
    ok "outside push owner exits 14 and keeps our notes out"
  else
    bad "outside push owner (exit $_rc, bare $_out_n)"
  fi

  _trwork="$(mktemp -d -p "$VTMP")"
  git init -q "$_trwork"
  _fx_id "$_trwork"
  echo notes > "$_trwork/AGENTS.md"
  git -C "$_trwork" add AGENTS.md && git -C "$_trwork" commit -qm notes
  git -C "$_trwork" remote add origin "git@github.com:fixture-owner/omalauncher.git"
  echo code > "$_trwork/code.txt"
  _before="$(git -C "$_trwork" rev-parse HEAD)"
  _rc=0; bash "$HOOKS/checkpoint.sh" "$_trwork" -m nope >/dev/null 2>&1 || _rc=$?
  _after="$(git -C "$_trwork" rev-parse HEAD)"
  if [ "$_rc" -eq 15 ] && [ "$_before" = "$_after" ]; then
    ok "tracked AGENTS.md on a foreign fork exits 15"
  else
    bad "tracked private file (exit $_rc)"
  fi

  _ourbare="$(mktemp -d -p "$VTMP")"
  git init -q --bare "$_ourbare/remote.git"
  _ourwork="$(mktemp -d -p "$VTMP")"
  git init -q "$_ourwork"
  _fx_id "$_ourwork"
  git -C "$_ourwork" config url."$_ourbare/remote.git".insteadOf "git@github.com:fixture-owner/some-app.git"
  echo code > "$_ourwork/code.txt"
  git -C "$_ourwork" add code.txt && git -C "$_ourwork" commit -qm code
  git -C "$_ourwork" remote add origin "git@github.com:fixture-owner/some-app.git"
  echo notes > "$_ourwork/AGENTS.md"
  mkdir -p "$_ourwork/docs"
  echo adr > "$_ourwork/docs/DECISIONS.md"
  _rc=0; bash "$HOOKS/checkpoint.sh" "$_ourwork" -m ours >/dev/null 2>&1 || _rc=$?
  _our_names="$(git -C "$_ourwork" show --name-only --format= HEAD)"
  if [ "$_rc" -eq 0 ] \
     && printf '%s\n' "$_our_names" | has -x AGENTS.md \
     && printf '%s\n' "$_our_names" | has -x docs/DECISIONS.md; then
    ok "a repo we own still commits AGENTS.md and docs/DECISIONS.md"
  else
    bad "owned repo hid AGENTS.md (exit $_rc)"
  fi

  # Owner veto by URL shape. A dry run decides before any transport, so these
  # need no remote: 14 is the veto, 0 is ours or unparsed.
  printf '%s\n' 'Host gh-work' '  HostName github.com' > "$VTMP/ssh-config"
  _veto_case() {
    local label="$1" want="$2" url="$3" w rc=0
    w="$(mktemp -d -p "$VTMP")"
    git init -q "$w"
    echo code > "$w/code.txt"
    git -C "$w" add code.txt && git -C "$w" commit -qm code
    git -C "$w" remote add origin "$url"
    if [ $# -ge 5 ]; then
      git -C "$w" config "$4" "$5"
    fi
    echo more >> "$w/code.txt"
    GIT_URL_SSH_CONFIG="$VTMP/ssh-config" bash "$HOOKS/checkpoint.sh" "$w" --dry-run >/dev/null 2>&1 || rc=$?
    if [ "$rc" -eq "$want" ]; then
      ok "$label (exit $want)"
    else
      bad "$label (exit $rc, wanted $want)"
    fi
  }
  _veto_case "ssh:// URL of another owner is vetoed" 14 'ssh://git@github.com/fixture-parent/app.git'
  _veto_case "ssh.github.com:443 URL of another owner is vetoed" 14 'ssh://git@ssh.github.com:443/fixture-parent/app.git'
  _veto_case "git:// URL of another owner is vetoed" 14 'git://github.com/fixture-parent/app.git'
  _veto_case "a non-git ssh user of another owner is vetoed" 14 'org-123@github.com:fixture-parent/app.git'
  _veto_case "our owner name on another host is vetoed" 14 'git@gitlab.example:fixture-owner/app.git'
  _veto_case "ssh:// URL of our owner is ours" 0 'ssh://git@github.com/fixture-owner/app.git'
  _veto_case "an ssh config alias of github.com is ours" 0 'git@gh-work:fixture-owner/app.git'
  _veto_case "an insteadOf alias that rewrites to our owner is ours" 0 'gh:fixture-owner/app' 'url.git@github.com:.insteadOf' 'gh:'
  _veto_case "an insteadOf alias that rewrites to another owner is vetoed" 14 'gh:fixture-parent/app' 'url.git@github.com:.insteadOf' 'gh:'
  _veto_case "an unparsed URL is not a veto" 0 "$VTMP/no-such-remote.git"

  _sitehome="$(mktemp -d -p "$VTMP")"
  _sitebare="$(mktemp -d -p "$VTMP")"
  git init -q --bare "$_sitebare/remote.git"
  _site="$_sitehome/Projects/sites/demo"
  mkdir -p "$_site/docs"
  git init -q "$_site"
  _fx_id "$_site"
  git -C "$_site" config url."$_sitebare/remote.git".insteadOf "git@github.com:fixture-owner/omalauncher.git"
  echo adr > "$_site/docs/DECISIONS.md"
  git -C "$_site" remote add origin "git@github.com:fixture-owner/omalauncher.git"
  _rc=0; HOME="$_sitehome" bash "$HOOKS/checkpoint.sh" "$_site" -m site >/dev/null 2>&1 || _rc=$?
  _site_names="$(git -C "$_site" show --name-only --format= HEAD 2>/dev/null || true)"
  if [ "$_rc" -eq 0 ] \
     && printf '%s\n' "$_site_names" | has -x docs/DECISIONS.md \
     && { [ ! -f "$_site/.git/info/exclude" ] || ! grep -q '/docs/DECISIONS.md' "$_site/.git/info/exclude"; }; then
    ok "sites checkout does not take the foreign exclude block"
  else
    bad "sites checkout hid docs/DECISIONS.md (exit $_rc)"
  fi
  rm -rf "$_fxbare" "$_fxwork" "$_outbare" "$_outwork" "$_trwork" "$_ourbare" "$_ourwork" "$_sitehome" "$_sitebare"
  run_fixtures "$HOOKS/checkpoint-test.sh"
else
  bad "hooks/checkpoint.sh not executable — checkpoint_project has no git half"
fi

echo "[notes-sync]"
if [ -x "$HOOKS/notes-sync.sh" ] && bash -n "$HOOKS/notes-sync.sh" 2>/dev/null; then
  ok "notes-sync.sh parses"
else
  bad "notes-sync.sh missing or does not parse"
fi
if grep -q 'private machine-notes' "$AGENTS_HOME/setup-infographic.svg"; then
  ok "infographic names private machine-notes"
else
  bad "infographic missing private machine-notes"
fi
if grep -qF 'session_transcript=retired' "$AGENTS_HOME/docs/DECISIONS.md" \
   && ! grep -qF 'for rel in session_compact.md session_transcript.md' "$HOOKS/notes-sync.sh" \
   && grep -qF 'Do not create `session_transcript.md`' "$RULES" \
   && ! grep -q 'session_transcript.md — HUMAN ONLY' "$AGENTS_HOME/setup-infographic.svg"; then
  ok "the retired session_transcript is named as retired in DECISIONS.md, AGENTS.md, and the figure"
else
  bad "a document or the figure still describes session_transcript as collected"
fi
if [ -f "$AGENTS_HOME/NOTES_REMOTE" ] \
   && grep -q 'NOTES_REMOTE' "$HOOKS/notes-sync.sh" \
   && grep -q 'setup)' "$HOOKS/notes-sync.sh" \
   && grep -q 'notes-sync.sh setup' "$RULES" \
   && grep -q 'notes-sync.sh setup' "$SETUP" \
   && grep -q 'no machine-notes clone' "$HOOKS/notes-sync.sh"; then
  ok "notes-sync setup path present in hook, NOTES_REMOTE, AGENTS.md, SETUP.md"
else
  bad "notes-sync setup path missing from hook, NOTES_REMOTE, AGENTS.md, or SETUP.md"
fi
# keep: setup.sh is a whole install, so its call of the notes clone is read, not run.
# The clone itself, its timeout, and the real-home guard are run in the fixtures below.
if grep -q 'NS_SRC" setup' "$AGENTS_HOME/setup.sh" \
   && grep -q 'machine-notes clone failed' "$AGENTS_HOME/setup.sh"; then
  ok "setup.sh calls the machine-notes clone, and a failed clone is a note, not a failed setup"
else
  bad "automatic machine-notes clone is not wired through setup.sh"
fi
_ns="$(mktemp -d -p "$VTMP")"; _nbare="$(mktemp -d -p "$VTMP")"; _np="$(mktemp -d -p "$VTMP")"
git init -q --bare "$_nbare/n.git"
git init -q "$_ns"
git -C "$_ns" config user.email verify@local
git -C "$_ns" config user.name verify
git -C "$_ns" config commit.gpgsign false
echo readme > "$_ns/README.md"
git -C "$_ns" add README.md && git -C "$_ns" commit -qm readme
git -C "$_ns" remote add origin "$_nbare/n.git"
git -C "$_ns" push -q -u origin HEAD
git init -q "$_np"
git -C "$_np" config user.email verify@local
git -C "$_np" config user.name verify
git -C "$_np" config commit.gpgsign false
echo code > "$_np/a.txt"
printf 'session_compact.md\nsession_transcript.md\nnotes.allow\n.env\n.local/\n' > "$_np/.gitignore"
git -C "$_np" add a.txt .gitignore && git -C "$_np" commit -qm code
git -C "$_np" remote add origin 'git@github.com:fixture-owner/notes-fixture.git'
echo alpha-compact > "$_np/session_compact.md"
printf 'alpha-transcript\n' > "$_np/session_transcript.md"
_rc=0
_out="$(NOTES_SYNC_TEST_ROOT="$_ns" bash "$HOOKS/notes-sync.sh" push "$_np" 2>/dev/null)" || _rc=$?
if [ "$_rc" -eq 0 ] && [ "$_out" = "notes: pushed" ] \
   && [ "$(git -C "$_ns" log -1 --format='%s')" = "notes: github.com/fixture-owner/notes-fixture" ] \
   && [ "$(git -C "$_ns" log -1 --format='%b')" = "$(printf 'session_compact.md\n')" ] \
   && [ "$(cat "$_ns/github.com/fixture-owner/notes-fixture/session_compact.md")" = "alpha-compact" ] \
   && [ ! -e "$_ns/github.com/fixture-owner/notes-fixture/session_transcript.md" ] \
   && ! git -C "$_ns" log -1 --format='%b' | has 'alpha-compact'; then
  ok "notes push copies bytes and does not quote them"
else
  bad "notes push (exit $_rc, out $_out)"
fi
_rc=0
_out="$(NOTES_SYNC_TEST_ROOT="$_ns" bash "$HOOKS/notes-sync.sh" push "$_np" 2>/dev/null)" || _rc=$?
if [ "$_rc" -eq 0 ] && [ "$_out" = "notes: current" ]; then
  ok "second notes push is current"
else
  bad "second notes push (exit $_rc, out $_out)"
fi
# An interrupted run leaves staged and untracked bytes in the notes clone.
# The next run parks them in a stash and carries on. Nothing is discarded.
echo half-copied > "$_ns/leftover.md"
echo staged > "$_ns/staged.md"
git -C "$_ns" add staged.md
_rc=0
_out="$(NOTES_SYNC_TEST_ROOT="$_ns" bash "$HOOKS/notes-sync.sh" push "$_np" 2>"$VTMP/notes-heal.err")" || _rc=$?
_parked="$(git -C "$_ns" stash show --include-untracked --name-only 'stash@{0}' 2>/dev/null || true)"
if [ "$_rc" -eq 0 ] && [ "$_out" = "notes: current" ] \
   && grep -q 'parked a leftover' "$VTMP/notes-heal.err" \
   && [ -z "$(git -C "$_ns" status --porcelain)" ] \
   && [ "$(git -C "$_ns" stash list | wc -l)" -eq 1 ] \
   && [[ "$_parked" == *leftover.md* ]] && [[ "$_parked" == *staged.md* ]]; then
  ok "a dirty notes clone is parked in a stash and the run continues"
else
  bad "dirty notes clone was not healed (exit $_rc, out $_out)"
fi
printf '%s\n' '.env' 'a.txt' > "$_np/notes.allow"
echo SECRETKEY > "$_np/.env"
_rc=0
_out="$(NOTES_SYNC_TEST_ROOT="$_ns" bash "$HOOKS/notes-sync.sh" push "$_np" 2>"$VTMP/notes-warn.txt")" || _rc=$?
if [ "$_rc" -eq 0 ] && [ "$_out" = "notes: pushed" ] \
   && ! git -C "$_ns" ls-files | has '/.env$' \
   && grep -q 'denied .env' "$VTMP/notes-warn.txt" \
   && grep -q 'tracked a.txt' "$VTMP/notes-warn.txt"; then
  ok "notes.allow denies .env and skips a tracked path"
else
  bad "notes.allow filter (exit $_rc)"
fi
# A glob or a backslash in notes.allow is refused, not expanded.
printf '%s\n' '.env' 'a.txt' 'docs/*.md' '*' 'a\b' 'x[1].md' 'what?.md' > "$_np/notes.allow"
_rc=0
NOTES_SYNC_TEST_ROOT="$_ns" bash "$HOOKS/notes-sync.sh" push "$_np" >/dev/null 2>"$VTMP/notes-glob.txt" || _rc=$?
if [ "$_rc" -eq 0 ] \
   && grep -qF 'rejected docs/*.md' "$VTMP/notes-glob.txt" \
   && grep -qFx 'notes: warn rejected *' "$VTMP/notes-glob.txt" \
   && grep -qF 'rejected a\b' "$VTMP/notes-glob.txt" \
   && grep -qF 'rejected x[1].md' "$VTMP/notes-glob.txt" \
   && grep -qF 'rejected what?.md' "$VTMP/notes-glob.txt"; then
  ok "notes.allow rejects a glob and a backslash"
else
  bad "notes.allow accepted a glob or a backslash (exit $_rc)"
fi
printf '%s\n' '.env' 'a.txt' > "$_np/notes.allow"
_np2="$(mktemp -d -p "$VTMP")"
git init -q "$_np2"
git -C "$_np2" config user.email verify@local
git -C "$_np2" config user.name verify
git -C "$_np2" config commit.gpgsign false
echo x > "$_np2/a.txt"
printf 'session_compact.md\nsession_transcript.md\nnotes.allow\n' > "$_np2/.gitignore"
git -C "$_np2" add a.txt .gitignore && git -C "$_np2" commit -qm x
git -C "$_np2" remote add origin 'git@github.com:fixture-owner/notes-fixture.git'
_rc=0
_out="$(NOTES_SYNC_TEST_ROOT="$_ns" bash "$HOOKS/notes-sync.sh" pull "$_np2" 2>/dev/null)" || _rc=$?
if [ "$_rc" -eq 0 ] && [ "$_out" = "notes: pulled" ] \
   && [ "$(cat "$_np2/session_compact.md")" = "alpha-compact" ] \
   && [ ! -e "$_np2/session_transcript.md" ]; then
  ok "fresh checkout installs notes"
else
  bad "fresh notes pull (exit $_rc, out $_out)"
fi
# A notes remote that cannot be reached: a pull skips and says why, a push fails.
_nsoff="$(mktemp -d -p "$VTMP")"
git clone -q "$_nbare/n.git" "$_nsoff/notes"
git -C "$_nsoff/notes" remote set-url origin "$_nsoff/gone.git"
_rc=0
_out="$(NOTES_SYNC_TEST_ROOT="$_nsoff/notes" bash "$HOOKS/notes-sync.sh" pull "$_np2" 2>"$VTMP/notes-off.err")" || _rc=$?
if [ "$_rc" -eq 0 ] && [ "$_out" = "notes: skipped" ] && grep -q 'fetch failed' "$VTMP/notes-off.err"; then
  ok "a pull that cannot fetch prints notes: skipped and the reason"
else
  bad "offline notes pull (exit $_rc, out $_out)"
fi
_rc=0
NOTES_SYNC_TEST_ROOT="$_nsoff/notes" bash "$HOOKS/notes-sync.sh" push "$_np2" >/dev/null 2>&1 || _rc=$?
[ "$_rc" -eq 1 ] && ok "a push that cannot fetch still fails (exit 1)" \
                 || bad "offline notes push (exit $_rc, wanted 1)"
echo remote-side > "$_ns/github.com/fixture-owner/notes-fixture/session_compact.md"
git -C "$_ns" add github.com/fixture-owner/notes-fixture/session_compact.md
git -C "$_ns" commit -qm remote
git -C "$_ns" push -q origin HEAD
echo local-side > "$_np/session_compact.md"
_rc=0
_out="$(NOTES_SYNC_TEST_ROOT="$_ns" bash "$HOOKS/notes-sync.sh" push "$_np" 2>"$VTMP/notes-div.err")" || _rc=$?
_merged="$_np/session_compact.md"
_notesf="$_ns/github.com/fixture-owner/notes-fixture/session_compact.md"
if [ "$_rc" -eq 0 ] && [ "$_out" = "notes: merged" ] \
   && grep -q 'notes-sync-merge' "$_merged" \
   && grep -q 'local-side' "$_merged" && grep -q 'remote-side' "$_merged" \
   && cmp -s "$_merged" "$_notesf" \
   && [ "$(git -C "$_ns" log -1 --format='%s')" = "notes: github.com/fixture-owner/notes-fixture" ] \
   && ! git -C "$_ns" log -1 --format='%B' | has 'local-side'; then
  ok "notes merge keeps both compact copies"
else
  bad "notes merge (exit $_rc, out $_out)"
fi
_rc=0
_out="$(NOTES_SYNC_TEST_ROOT="$_ns" bash "$HOOKS/notes-sync.sh" push "$_np" 2>/dev/null)" || _rc=$?
if [ "$_rc" -eq 0 ] && [ "$_out" = "notes: current" ]; then
  ok "second merge push is current"
else
  bad "second merge push (exit $_rc, out $_out)"
fi
printf '%s\n' 'session_transcript.md' >> "$_np/notes.allow"
printf 'new-transcript\n' > "$_np/session_transcript.md"
_rc=0
_out="$(NOTES_SYNC_TEST_ROOT="$_ns" bash "$HOOKS/notes-sync.sh" push "$_np" 2>"$VTMP/notes-tr.txt")" || _rc=$?
if [ "$_rc" -eq 0 ] && grep -q 'blocked session_transcript.md' "$VTMP/notes-tr.txt" \
   && ! git -C "$_ns" ls-files | has 'session_transcript.md' \
   && [ "$(cat "$_np/session_transcript.md")" = "new-transcript" ]; then
  ok "notes push does not collect session_transcript.md"
else
  bad "notes transcript block (exit $_rc, out $_out)"
fi
printf '%s\n' 'explain/brief.md' >> "$_np/notes.allow"
mkdir -p "$_np/explain"
printf 'brief\n' > "$_np/explain/brief.md"
_rc=0
_out="$(NOTES_SYNC_TEST_ROOT="$_ns" bash "$HOOKS/notes-sync.sh" push "$_np" 2>"$VTMP/notes-ex.txt")" || _rc=$?
if [ "$_rc" -eq 0 ] && grep -q 'blocked explain/brief.md' "$VTMP/notes-ex.txt" \
   && ! git -C "$_ns" ls-files | has 'explain/brief.md' \
   && [ "$(cat "$_np/explain/brief.md")" = "brief" ]; then
  ok "notes push does not collect explain/"
else
  bad "notes explain block (exit $_rc, out $_out)"
fi
rm -rf "$_np/explain"
grep -vx 'explain/brief.md' "$_np/notes.allow" > "$_np/notes.allow.tmp"
mv "$_np/notes.allow.tmp" "$_np/notes.allow"
_np3="$(mktemp -d -p "$VTMP")"
git init -q "$_np3"
git -C "$_np3" config user.email verify@local
git -C "$_np3" config user.name verify
git -C "$_np3" config commit.gpgsign false
echo x > "$_np3/a.txt"
printf 'session_compact.md\nsession_transcript.md\nnotes.allow\n' > "$_np3/.gitignore"
git -C "$_np3" add a.txt .gitignore && git -C "$_np3" commit -qm x
git -C "$_np3" remote add origin 'git@github.com:fixture-owner/notes-fixture.git'
echo desktop-only-line > "$_np3/session_compact.md"
_rc=0
_out="$(NOTES_SYNC_TEST_ROOT="$_ns" bash "$HOOKS/notes-sync.sh" pull "$_np3" 2>/dev/null)" || _rc=$?
if [ "$_rc" -eq 0 ] && [ "$_out" = "notes: merged" ] \
   && grep -q 'desktop-only-line' "$_np3/session_compact.md" \
   && grep -q 'local-side' "$_np3/session_compact.md" \
   && cmp -s "$_np3/session_compact.md" "$_notesf"; then
  ok "no-base pull merges both compacts and publishes"
else
  bad "no-base merge (exit $_rc, out $_out)"
fi
printf '*.patch\n' >> "$_np/.gitignore"
printf '%s\n' '.env' 'a.txt' 'foo.patch' > "$_np/notes.allow"
printf 'patch-v1\n' > "$_np/foo.patch"
_rc=0
_out="$(NOTES_SYNC_TEST_ROOT="$_ns" bash "$HOOKS/notes-sync.sh" push "$_np" 2>/dev/null)" || _rc=$?
printf 'patch-remote\n' > "$_ns/github.com/fixture-owner/notes-fixture/foo.patch"
git -C "$_ns" add github.com/fixture-owner/notes-fixture/foo.patch
git -C "$_ns" commit -qm remote-patch
git -C "$_ns" push -q origin HEAD
printf 'patch-local\n' > "$_np/foo.patch"
_compact_before="$(cat "$_np/session_compact.md")"
_rc=0
NOTES_SYNC_TEST_ROOT="$_ns" bash "$HOOKS/notes-sync.sh" push "$_np" >"$VTMP/notes-div.out" 2>"$VTMP/notes-div.err" || _rc=$?
if [ "$_rc" -eq 23 ] && grep -q 'notes: diverge foo.patch' "$VTMP/notes-div.err" \
   && [ "$(cat "$_np/foo.patch")" = "patch-local" ] \
   && [ "$(cat "$_ns/github.com/fixture-owner/notes-fixture/foo.patch")" = "patch-remote" ] \
   && [ "$(cat "$_np/session_compact.md")" = "$_compact_before" ]; then
  ok "non-markdown conflict exits 23 and writes nothing"
else
  bad "patch diverge (exit $_rc)"
fi
rm -f "$_np/session_compact.md"
echo gone-side > "$_ns/github.com/fixture-owner/notes-fixture/session_compact.md"
git -C "$_ns" add github.com/fixture-owner/notes-fixture/session_compact.md
git -C "$_ns" commit -qm gone
git -C "$_ns" push -q origin HEAD
_rc=0
NOTES_SYNC_TEST_ROOT="$_ns" bash "$HOOKS/notes-sync.sh" push "$_np" >"$VTMP/notes-div.out" 2>"$VTMP/notes-div.err" || _rc=$?
if [ "$_rc" -eq 23 ] && grep -q 'notes: diverge session_compact.md' "$VTMP/notes-div.err" \
   && [ ! -e "$_np/session_compact.md" ] \
   && [ "$(cat "$_ns/github.com/fixture-owner/notes-fixture/session_compact.md")" = "gone-side" ]; then
  ok "delete versus edit exits 23 and writes nothing"
else
  bad "delete diverge (exit $_rc)"
fi
_before_ns="$(git -C "$_ns" rev-parse HEAD)"
# Raw origin URL stays the notes key. insteadOf keeps checkpoint's fetch off the network.
git -C "$_np" config url."$_nbare/n.git".insteadOf "git@github.com:fixture-owner/notes-fixture.git"
_rc=0
NOTES_SYNC_TEST_ROOT="$_ns" bash "$HOOKS/checkpoint.sh" "$_np" --dry-run >"$VTMP/notes-dry.out" 2>&1 || _rc=$?
# One state, one answer: a dirty tree and a reachable remote of ours is exit 0.
if [ "$_rc" -eq 0 ]; then
  if grep -q 'notes:' "$VTMP/notes-dry.out"; then
    bad "dry-run mentioned notes"
  elif [ "$(git -C "$_ns" rev-parse HEAD)" != "$_before_ns" ]; then
    bad "dry-run moved the notes clone"
  else
    ok "dry-run returns before notes"
  fi
else
  bad "dry-run exit $_rc"
fi
_rc=0
NOTES_SYNC_TEST_ROOT="$_ns" bash "$HOOKS/checkpoint.sh" "$_np" >"$VTMP/notes-live.out" 2>&1 || _rc=$?
if grep -q 'notes: skipped' "$VTMP/notes-live.out" \
   && [ "$(git -C "$_ns" rev-parse HEAD)" = "$_before_ns" ]; then
  ok "checkpoint drops NOTES_SYNC_TEST_ROOT and skips /tmp"
else
  bad "checkpoint test-root guard (exit $_rc)"
fi
if [ -n "$_notes_pin" ]; then
  if [ "$(git -C "$_notes_real" rev-parse HEAD)" = "$_notes_pin" ]; then
    ok "fixtures did not write the real machine-notes clone"
  else
    bad "fixtures moved the real machine-notes clone"
  fi
else
  ok "no machine-notes clone yet (fixture pin skipped)"
fi
# --- notes-sync setup: the one-time clone path for a fresh machine ---------
_nsu="$(mktemp -d -p "$VTMP")"
_nrf="$(mktemp -p "$VTMP")"
_nbare2="$(mktemp -d -p "$VTMP")"
_nclp="$(mktemp -d -p "$VTMP")"
_nclone="$_nclp/machine-notes"
git init -q --bare "$_nbare2/notes.git"
printf '%s\n' "$_nbare2/notes.git" > "$_nrf"
if NOTES_REMOTE_FILE="$_nrf" NOTES_SYNC_TEST_ROOT="$_nclone" bash "$HOOKS/notes-sync.sh" setup >"$VTMP/notes-setup.out" 2>"$VTMP/notes-setup.err" \
   && grep -q 'notes: ready' "$VTMP/notes-setup.out" \
   && [ -e "$_nclone/.git" ]; then
  ok "notes-sync setup clones NOTES_REMOTE"
else
  bad "notes-sync setup failed to clone"
fi
if NOTES_REMOTE_FILE="$_nrf" NOTES_SYNC_TEST_ROOT="$_nclone" bash "$HOOKS/notes-sync.sh" setup >"$VTMP/notes-setup2.out" 2>/dev/null \
   && grep -q 'notes: ready' "$VTMP/notes-setup2.out"; then
  ok "notes-sync setup is idempotent"
else
  bad "notes-sync setup is not idempotent"
fi
printf '%s\n' "$_nbare2/no-such-repo.git" > "$_nrf"
_nclp2="$(mktemp -d -p "$VTMP")"
_nclone2="$_nclp2/machine-notes"
if NOTES_REMOTE_FILE="$_nrf" NOTES_SYNC_TEST_ROOT="$_nclone2" bash "$HOOKS/notes-sync.sh" setup >/dev/null 2>"$VTMP/notes-setup-miss.err"; then
  bad "notes-sync setup cloned a missing remote"
elif grep -q 'clone failed' "$VTMP/notes-setup-miss.err"; then
  ok "notes-sync setup names the missing private repo"
else
  bad "notes-sync setup failure message is not actionable"
fi
_npp="$(mktemp -d -p "$VTMP")"
_nsproj="$_npp/proj"
_nsempty="$(mktemp -d -p "$VTMP")"
mkdir -p "$_nsproj"
git -C "$_nsproj" init -q
git -C "$_nsproj" config user.email verify@local
git -C "$_nsproj" config user.name verify
git -C "$_nsproj" remote add origin git@github.com:someone/nsproj.git
git -C "$_nsproj" commit -qm x --allow-empty
if NOTES_SYNC_TEST_ROOT="$_nsempty" bash "$HOOKS/notes-sync.sh" push "$_nsproj" >"$VTMP/notes-skip.out" 2>"$VTMP/notes-skip.err" \
   && grep -q 'notes: skipped' "$VTMP/notes-skip.out" \
   && grep -q 'no machine-notes clone' "$VTMP/notes-skip.err" \
   && grep -q 'notes-sync.sh setup' "$VTMP/notes-skip.err" \
   && [ ! -e "$_nsempty/.git" ]; then
  ok "missing clone prints the setup hint and exits 0"
else
  bad "missing clone hint wrong or exit non-zero"
fi
# Auto-clone uses a fake home. No origin, so the run stops after the clone and does not commit.
_autohome="$(mktemp -d -p "$VTMP")"
_autobare="$(mktemp -d -p "$VTMP")"
_autorf="$(mktemp -p "$VTMP")"
mkdir -p "$_autohome/Projects/proj"
git init -q --bare "$_autobare/notes.git"
printf '%s\n' "$_autobare/notes.git" > "$_autorf"
git -C "$_autohome/Projects/proj" init -q
git -C "$_autohome/Projects/proj" config user.email verify@local
git -C "$_autohome/Projects/proj" config user.name verify
_rc=0
_out="$(NOTES_SYNC_HOME="$_autohome" NOTES_REMOTE_FILE="$_autorf" bash "$HOOKS/notes-sync.sh" push "$_autohome/Projects/proj" 2>"$VTMP/notes-auto.err")" || _rc=$?
if [ "$_rc" -eq 0 ] && [ "$_out" = "notes: skipped" ] \
   && [ -e "$_autohome/.local/share/machine-notes/.git" ] \
   && ! git -C "$_autohome/.local/share/machine-notes" rev-parse --verify HEAD >/dev/null 2>&1; then
  ok "missing real clone is created on push and does not commit"
else
  bad "auto-clone push (exit $_rc, out $_out)"
fi
printf '%s\n' "$_autobare/missing.git" > "$_autorf"
_autohome2="$(mktemp -d -p "$VTMP")"
mkdir -p "$_autohome2/Projects/proj"
git -C "$_autohome2/Projects/proj" init -q
_rc=0
_out="$(NOTES_SYNC_HOME="$_autohome2" NOTES_REMOTE_FILE="$_autorf" bash "$HOOKS/notes-sync.sh" push "$_autohome2/Projects/proj" 2>"$VTMP/notes-auto-miss.err")" || _rc=$?
if [ "$_rc" -eq 0 ] && [ "$_out" = "notes: skipped" ] \
   && [ ! -e "$_autohome2/.local/share/machine-notes/.git" ] \
   && grep -q 'clone failed' "$VTMP/notes-auto-miss.err" \
   && grep -q 'no machine-notes clone' "$VTMP/notes-auto-miss.err"; then
  ok "failed auto-clone still skips and exits 0"
else
  bad "failed auto-clone (exit $_rc, out $_out)"
fi
# NOTES_REMOTE with no URL line: notes are off. setup says so and exits 0, makes
# no clone, and a push skips without sending the person to `setup` in a circle.
_offhome="$(mktemp -d -p "$VTMP")"
_offrf="$(mktemp -p "$VTMP")"
printf '%s\n' '# no private notes repo on this fork' '' > "$_offrf"
mkdir -p "$_offhome/Projects/proj"
git -C "$_offhome/Projects/proj" init -q
_rc=0
_out="$(NOTES_SYNC_HOME="$_offhome" NOTES_REMOTE_FILE="$_offrf" bash "$HOOKS/notes-sync.sh" setup 2>"$VTMP/notes-off.err")" || _rc=$?
_rc2=0
_out2="$(NOTES_SYNC_HOME="$_offhome" NOTES_REMOTE_FILE="$_offrf" bash "$HOOKS/notes-sync.sh" push "$_offhome/Projects/proj" 2>"$VTMP/notes-off2.err")" || _rc2=$?
if [ "$_rc" -eq 0 ] && [ "$_out" = "notes: off" ] && [ "$_rc2" -eq 0 ] && [ "$_out2" = "notes: skipped" ] \
   && [ ! -e "$_offhome/.local/share/machine-notes" ] \
   && ! grep -q 'enable with' "$VTMP/notes-off2.err" && grep -q 'notes: off' "$VTMP/notes-off2.err"; then
  ok "NOTES_REMOTE with no URL turns notes off: setup exits 0, nothing is cloned, a push skips"
else
  bad "notes-off (setup exit $_rc out '$_out'; push exit $_rc2 out '$_out2')"
fi
_realhome="$(getent passwd "$(id -un)" | awk -F: '{print $6; exit}')"
_rc=0
NOTES_SYNC_HOME="$_realhome" bash "$HOOKS/notes-sync.sh" setup >/dev/null 2>"$VTMP/notes-home-real.err" || _rc=$?
if [ "$_rc" -ne 0 ] && grep -q 'NOTES_SYNC_HOME is the real home' "$VTMP/notes-home-real.err"; then
  ok "NOTES_SYNC_HOME cannot retarget the real home"
else
  bad "NOTES_SYNC_HOME real-home guard (exit $_rc)"
fi
if [ -n "$_notes_pin" ]; then
  if [ "$(git -C "$_notes_real" rev-parse HEAD)" = "$_notes_pin" ]; then
    ok "auto-clone fixtures did not write the real machine-notes clone"
  else
    bad "auto-clone fixtures moved the real machine-notes clone"
  fi
fi
rm -rf "$_nsu" "$_nrf" "$_nbare2" "$_nclp" "$_nclp2" "$_npp" "$_nsempty" "$_autohome" "$_autohome2" "$_autobare" "$_offhome" "$_offrf"
rm -f "$VTMP/notes-setup.out" "$VTMP/notes-setup.err" "$VTMP/notes-setup2.out" "$VTMP/notes-setup-miss.err" "$VTMP/notes-skip.out" "$VTMP/notes-skip.err"
rm -rf "$_ns" "$_nbare" "$_np" "$_np2" "$_np3"
rm -f "$VTMP/notes-warn.txt" "$VTMP/notes-div.out" "$VTMP/notes-div.err" "$VTMP/notes-dry.out" "$VTMP/notes-live.out"

fixture_env_off
run_fixtures "$HOOKS/notes-sync-test.sh"

echo "[playbooks]"
# Every playbook has one row in the table in AGENTS.md, every row has its file,
# and each file starts the way an agent is told to expect: a title, then when to read it.
_pb_out="$(CANON="$CANON" PB="$PLAYBOOKS" python3 - <<'PYPB' 2>&1
import os
import re
import sys

text = open(os.environ["CANON"], encoding="utf-8").read()
m = re.search(r"^## Playbooks — read before you act\n(.*?)(?=^## |\Z)", text, re.S | re.M)
rows = re.findall(r"`~/\.agents/playbooks/([a-z0-9-]+\.md)`", m.group(1)) if m else []
pb = os.environ["PB"]
files = sorted(f for f in os.listdir(pb) if f.endswith(".md")) if os.path.isdir(pb) else []
why = []
if not m:
    why.append("AGENTS.md has no '## Playbooks — read before you act' section")
if sorted(rows) != files:
    why.append("the table and playbooks/ differ: " + " ".join(sorted(set(rows) ^ set(files))))
if len(rows) != len(set(rows)):
    why.append("a playbook is listed twice")
for f in files:
    lines = [l for l in open(os.path.join(pb, f), encoding="utf-8").read().splitlines() if l.strip()]
    if len(lines) < 3 or not lines[0].startswith("# ") or not lines[1].startswith("Read when: "):
        why.append(f"{f}: line 1 must be '# Title', and the next line 'Read when: ...'")
# A path named anywhere in the rules must be a file that exists.
for name in set(re.findall(r"~/\.agents/playbooks/([a-z0-9-]+\.md)", text)):
    if name not in files:
        why.append(f"AGENTS.md names playbooks/{name}, which does not exist")
for f in files:
    body = open(os.path.join(pb, f), encoding="utf-8").read()
    for name in set(re.findall(r"~/\.agents/playbooks/([a-z0-9-]+\.md)", body)):
        if name not in files:
            why.append(f"{f} names playbooks/{name}, which does not exist")
print("; ".join(why))
sys.exit(1 if why else 0)
PYPB
)" && ok "every playbook has one row in AGENTS.md, every row has its file, and each file says when to read it" \
   || bad "playbooks and the table in AGENTS.md disagree: $_pb_out"
# AGENTS.md loads into every session of every tool. A body that grows back into
# it is paid for on every turn, so the size is a check and not a hope. The cap is
# also a hard limit of one tool: Antigravity CLI cuts a rules file off at 24,000
# bytes and says nothing, so it must not be raised.
_canon_bytes="$(wc -c < "$CANON")"
if [ "$_canon_bytes" -le 24000 ]; then
  ok "AGENTS.md is $_canon_bytes bytes, under the 24000 cap"
else
  bad "AGENTS.md is $_canon_bytes bytes; the cap is 24000 (Antigravity CLI truncates past it). Move a body to playbooks/ and add its row"
fi
if git -C "$AGENTS_HOME" rev-parse --git-dir >/dev/null 2>&1; then
  _pb_untracked="$(git -C "$AGENTS_HOME" ls-files --others --exclude-standard -- playbooks | head -n 3 | tr '\n' ' ')"
  [ -z "$_pb_untracked" ] && ok "every playbook is tracked" || bad "untracked playbook(s): $_pb_untracked"
fi

echo "[vps-sites]"
# playbooks/vps-sites.md is text an agent acts on against a live server, so its
# rules are checked as rules: each server's section carries the same two
# patterns in a case-insensitive form, the patterns block and pass the paths the
# file says they do, the public file names no real server, and nothing that runs
# at install, login, or on a schedule names it. Installing 1config changes no server.
_vps_out="$(PB="$PLAYBOOKS" ROOT="$AGENTS_HOME" python3 - <<'PYVPS' 2>&1
import os
import re
import sys

root = os.environ["ROOT"]
try:
    text = open(os.path.join(os.environ["PB"], "vps-sites.md"), encoding="utf-8").read()
except OSError:
    print("playbooks/vps-sites.md is missing")
    sys.exit(1)
why = []
ENV = r"(^|/)\.env(\.[^/]*)?/?$"
GIT = r"(^|/)\.git(/.*)?$"
# The mark that makes the pattern case-insensitive, on the pattern's own line.
servers = {"OpenLiteSpeed": "[NC", "nginx": "~*", "Apache": "[NC", "Caddy": "(?i)"}
for name, mark in servers.items():
    m = re.search(r"^### %s\n(.*?)(?=^##+ |\Z)" % re.escape(name), text, re.S | re.M)
    if not m:
        why.append(f"no '### {name}' section")
        continue
    lines = m.group(1).splitlines()
    for label, pat in ((".env", ENV), (".git", GIT)):
        hits = [l for l in lines if pat in l]
        if not hits:
            why.append(f"{name}: the {label} pattern is missing or was changed")
        elif not all(mark in l for l in hits):
            why.append(f"{name}: a {label} line lacks {mark}, so it is case-sensitive")
block = ["/.env", "/.env.local", "/.env.production", "/.ENV", "/.Env.Local", "/.env/", "/sub/.env",
         "/sub/.env.production", "/sub/missing/.env.bak", "/.git", "/.git/", "/.git/config", "/.GIT/config",
         "/.git/objects/ab/cdef", "/sub/.git/config", "/a/b/c/.git/HEAD"]
passes = ["/", "/index.html", "/sub/page.html", "/.well-known/acme-challenge/token", "/.well-known/security.txt",
          "/environment", "/environment/", "/env.html", "/.envrc", "/.gitignore", "/.github/workflows/x.yml",
          "/my.env.html", "/git/config", "/sub/.environment"]
env_re, git_re = re.compile(ENV, re.I), re.compile(GIT, re.I)
for path in block:
    if not (env_re.search(path) or git_re.search(path)):
        why.append(f"the patterns do not block {path}")
for path in passes:
    if env_re.search(path) or git_re.search(path):
        why.append(f"the patterns block {path}")
# The four Cloudflare defaults are set by the agent, so the calls must be there.
cf = re.search(r"^## Cloudflare[^\n]*\n(.*?)(?=^## |\Z)", text, re.S | re.M)
for needle in ('"value": "strict"', '"proxied": true', 'settings/always_use_https', '"fight_mode": true'):
    if not cf or needle not in cf.group(1):
        why.append(f"the Cloudflare section lacks the default {needle}")
# A public file: no address and no domain of a real server.
for ip in set(re.findall(r"\b(?:\d{1,3}\.){3}\d{1,3}\b", text)):
    if ip != "127.0.0.1":
        why.append(f"an IPv4 address in the playbook: {ip}")
tld = r"(?:com|net|org|io|ai|dev|app|xyz|cloud|site|online|info)"
for host in set(re.findall(r"\b(?:[a-z0-9-]+\.)+%s\b" % tld, text, re.I)):
    if host.lower() != "example.com" and not host.lower().endswith(".example.com"):
        why.append(f"a domain other than example.com in the playbook: {host}")
# Text only. hooks/welcome.js is prose for a person and runs nothing.
scripts = ["setup.sh", "sync.sh", "uninstall.sh"]
for d in ("hooks", "updater", "systemd", "boot-dashboard", "bin", "omarchy-plugin"):
    for base, dirs, files in os.walk(os.path.join(root, d)):
        dirs[:] = [x for x in dirs if x != "__pycache__"]
        scripts += [os.path.relpath(os.path.join(base, f), root) for f in files]
for rel in scripts:
    if rel == os.path.join("hooks", "welcome.js"):
        continue
    try:
        body = open(os.path.join(root, rel), encoding="utf-8", errors="ignore").read()
    except OSError:
        continue
    if "vps-sites" in body:
        why.append(f"{rel} names the playbook: it must stay text an agent reads")
# The places a person or an agent comes from.
for rel in ("README.md", "SETUP.md", os.path.join("playbooks", "create-project.md")):
    try:
        if "vps-sites.md" not in open(os.path.join(root, rel), encoding="utf-8").read():
            why.append(f"{rel} does not link playbooks/vps-sites.md")
    except OSError:
        why.append(f"{rel} is missing")
print("; ".join(why))
sys.exit(1 if why else 0)
PYVPS
)" && ok "vps-sites: four servers carry the same two patterns, the path table holds, the four Cloudflare defaults are there, no real server is named, no script runs it" \
   || bad "playbooks/vps-sites.md: $_vps_out"

echo "[rule oracles]"
if [ -x "$HOOKS/rule-oracles.sh" ]; then
  if bash "$HOOKS/rule-oracles.sh"; then
    ok "rule-oracles.sh fixtures"
  else
    bad "rule-oracles.sh fixtures failed"
  fi
else
  bad "hooks/rule-oracles.sh not executable"
fi
if grep -q 'rule-oracles.sh' "$RULES" && grep -q 'rule-oracles.sh' "$SETUP"; then
  ok "rule-oracles documented in AGENTS.md and SETUP.md"
else
  bad "rule-oracles missing from AGENTS.md or SETUP.md"
fi
# The file lists this owner's forks. A fork of 1config lists its own, or none.
if [ -f "$AGENTS_HOME/fork-parents.txt" ] \
   && awk '
        /^[[:space:]]*(#|$)/ { next }
        NF != 2 || $1 !~ /^[A-Za-z0-9._-]+\/[A-Za-z0-9._-]+$/ || $2 !~ /^[A-Za-z0-9._-]+\/[A-Za-z0-9._-]+$/ { bad = 1 }
        END { exit bad ? 1 : 0 }
      ' "$AGENTS_HOME/fork-parents.txt"; then
  ok "fork-parents.txt lines are ourOwner/repo parentOwner/repo"
else
  bad "fork-parents.txt missing, or a line is not ourOwner/repo parentOwner/repo"
fi

echo "[policy keys]"
if [ -f "$AGENTS_HOME/docs/DECISIONS.md" ]; then
  declare -A _pol_val _pol_n
  _pol_line=0
  while IFS= read -r _pol_row || [ -n "$_pol_row" ]; do
    _pol_line=$((_pol_line + 1))
    case "$_pol_row" in
      '**Policy:** '*) ;;
      *) continue ;;
    esac
    _pol_rest="${_pol_row#\*\*Policy:\*\* }"
    if [[ "$_pol_rest" =~ ^([a-z][a-z0-9_]*)=([A-Za-z0-9._-]+)$ ]]; then
      _pk="${BASH_REMATCH[1]}"
      _pv="${BASH_REMATCH[2]}"
      if [ -n "${_pol_val[$_pk]+x}" ]; then
        bad "policy key $_pk assigned twice (${_pol_val[$_pk]} and $_pv)"
      else
        _pol_val[$_pk]="$_pv"
      fi
      _pol_n[$_pk]=$((${_pol_n[$_pk]:-0} + 1))
    elif [[ "$_pol_rest" =~ ^([a-z][a-z0-9_]*)\ superseded-by\ (.+)$ ]]; then
      _ptarget="${BASH_REMATCH[2]}"
      if grep -qxF "## $_ptarget" "$AGENTS_HOME/docs/DECISIONS.md"; then
        :
      else
        bad "policy superseded-by target missing: $_ptarget"
      fi
    else
      bad "malformed policy line $_pol_line: $_pol_rest"
    fi
  done < "$AGENTS_HOME/docs/DECISIONS.md"
  for _pk in bash_without_prompt caveman paper_author lean_scaffold; do
    if [ -n "${_pol_val[$_pk]+x}" ]; then
      ok "policy $_pk=${_pol_val[$_pk]}"
    else
      bad "policy key $_pk has no active value"
    fi
  done
  unset _pol_val _pol_n _pol_row _pol_rest _pk _pv _ptarget _pol_line
else
  bad "docs/DECISIONS.md missing — no policy keys"
fi

echo "[kill tokens]"
_killdeny="$HOOKS/kill-tokens.deny"
if [ -f "$_killdeny" ]; then
  ok "kill-tokens.deny present"
else
  bad "kill-tokens.deny missing"
fi
if [ -f "$_killdeny" ]; then
  _tok="$(grep -vE '^[[:space:]]*(#|$)' "$_killdeny" | head -n 1 || true)"
  if [ -n "$_tok" ]; then
    _setup_body="$(awk '
      /^```gitignore$/ { s = 1; next }
      /^```$/ && s { s = 0; next }
      !s { print }
    ' "$SETUP")"
    _kill_hit=0
    while IFS= read -r _tok || [ -n "$_tok" ]; do
      case "$_tok" in
        ''|'#'*) continue ;;
      esac
      _tok="${_tok%$'\r'}"
      for _kf in "$CANON" "$PLAYBOOKS"/*.md "$AGENTS_HOME/README.md" \
                 "$TEMPLATE/AGENTS.md" "$TEMPLATE/session_compact.md" \
                 "$TEMPLATE/session_transcript.md" "$TEMPLATE/docs/DECISIONS.md"; do
        [ -f "$_kf" ] || continue
        if grep -F -q -- "$_tok" "$_kf"; then
          bad "retired name in ${_kf#"$AGENTS_HOME"/}"
          _kill_hit=1
        fi
      done
      if printf '%s\n' "$_setup_body" | grep -F -q -- "$_tok"; then
        bad "retired name in SETUP.md outside the gitignore sample"
        _kill_hit=1
      fi
    done < "$_killdeny"
    [ "$_kill_hit" -eq 0 ] && ok "retired names absent from the prompt and templates"
  else
    ok "kill-tokens.deny is empty (legal)"
  fi
fi

# The two guards, against a scratch home: a stray rules file waits for a person,
# and no script or model merges it.
run_fixtures "$HOOKS/guards-test.sh"

# watch-stale.sh behaviour. A watch that never fires is worse than none, so the
# stale verdict and the exit line are both exercised against a real scratch process.
echo "[watch-stale.sh behaviour]"
if [ -x "$HOOKS/watch-stale.sh" ]; then
  _rc=0; bash "$HOOKS/watch-stale.sh" >/dev/null 2>&1 || _rc=$?
  [ "$_rc" -eq 2 ] && ok "rejects missing arguments (exit 2)" \
                   || bad "watch-stale.sh accepted missing arguments (exit $_rc, wanted 2)"
  # A pid above pid_max cannot exist, so this is the no-such-process path, not a race.
  _rc=0; bash "$HOOKS/watch-stale.sh" 4194305 - 1 >/dev/null 2>&1 || _rc=$?
  [ "$_rc" -eq 3 ] && ok "rejects a pid that does not exist (exit 3)" \
                   || bad "watch-stale.sh accepted a dead pid (exit $_rc, wanted 3)"
  _wstmp="$(mktemp -d -p "$VTMP")"
  : > "$_wstmp/run.log"
  sleep 3 &
  _wspid=$!
  _wsout="$(bash "$HOOKS/watch-stale.sh" "$_wspid" "$_wstmp/run.log" 1 2>&1 || true)"
  wait "$_wspid" 2>/dev/null || true
  case "$_wsout" in
    *STALE*) ok "flags an idle pid with a flat log as STALE" ;;
    *)       bad "watch-stale.sh missed a stale run: ${_wsout:-<no output>}" ;;
  esac
  case "$_wsout" in
    *EXITED*) ok "ends with EXITED once the pid is gone" ;;
    *)        bad "watch-stale.sh did not report EXITED: ${_wsout:-<no output>}" ;;
  esac
  # A wrapper that only waits while its child burns CPU is alive, not stale:
  # the watch sums CPU over the whole tree under the pid it is given.
  bash -c 'timeout 3 sh -c "while :; do :; done"; true' &
  _wspid=$!
  _wsout="$(bash "$HOOKS/watch-stale.sh" "$_wspid" "$_wstmp/run.log" 2 2>&1 || true)"
  wait "$_wspid" 2>/dev/null || true
  case "$_wsout" in
    *"[+0m] alive"*) ok "counts a child's CPU when the watched pid is a wrapper" ;;
    *)               bad "watch-stale.sh called a busy child under a wrapper stale: ${_wsout:-<no output>}" ;;
  esac
  rm -rf "$_wstmp"
else
  bad "hooks/watch-stale.sh not executable — detached runs have no staleness watch"
fi

BD="$AGENTS_HOME/boot-dashboard"
if [ -d "$BD" ]; then
  [ -x "$BD/dashboard.sh" ] && ok "boot-dashboard/dashboard.sh" || bad "boot-dashboard/dashboard.sh missing/not exec"
  [ -x "$BD/launch.sh" ] && ok "boot-dashboard/launch.sh" || bad "boot-dashboard/launch.sh missing/not exec"
  DESK_SRC="$BD/agents-boot-status.desktop"
  DESK_DST="$HOME/.config/autostart/agents-boot-status.desktop"
  if [ ! -f "$DESK_SRC" ]; then
    bad "boot-dashboard desktop source missing"
  elif grep -qE '^(OnlyShowIn|NotShowIn)=' "$DESK_SRC"; then
    bad "boot-dashboard desktop file is filtered to selected desktops"
  else
    ok "boot-dashboard XDG autostart is cross-desktop (Wayland + X11)"
  fi
  if ! machine; then
    :
  elif [ -f "$DESK_DST" ]; then
    if [ -f "$DESK_SRC" ] && cmp -s <(sed "s|^Exec=.*|Exec=$BD/launch.sh|" "$DESK_SRC") "$DESK_DST"; then
      ok "installed boot-dashboard autostart matches source"
    else
      bad "installed boot-dashboard autostart differs from source (run setup.sh)"
    fi
    if grep -qE '^(OnlyShowIn|NotShowIn)=' "$DESK_DST"; then
      bad "installed boot-dashboard autostart excludes some desktops (run setup.sh)"
    else
      ok "installed boot-dashboard autostart has no desktop filter"
    fi
  else
    bad "autostart desktop missing (run setup.sh)"
  fi
else
  note "boot-dashboard/ missing"
fi

# --- symlinks (tool-facing names stay AGENTS.md / CLAUDE.md) ---------------
echo "[symlinks]"
if machine; then
for link in "$HOME/.grok/AGENTS.md" "$HOME/.config/opencode/AGENTS.md" "$HOME/.claude/CLAUDE.md" "$HOME/.cursor/AGENTS.md"; do
  if [ -L "$link" ] && [ "$(readlink -f "$link")" = "$CANON" ]; then
    ok "$link → canonical"
  else
    bad "$link not a symlink to $CANON (run setup.sh)"
  fi
done
if [ -f "$HOME/.cursor/rules/1config.mdc" ]; then
  cursor_tmp="$(mktemp -p "$VTMP")"
  {
    printf '%s\n' '---'
    printf '%s\n' 'description: 1config global rules (generated — edit ~/.agents/AGENTS.md)'
    printf '%s\n' 'alwaysApply: true'
    printf '%s\n' '---'
    printf '\n'
    cat "$CANON"
  } > "$cursor_tmp"
  if cmp -s "$cursor_tmp" "$HOME/.cursor/rules/1config.mdc"; then
    ok "cursor user rule matches canonical"
  else
    bad "cursor user rule DRIFT — ~/.cursor/rules/1config.mdc ≠ canonical (run setup.sh)"
  fi
  rm -f "$cursor_tmp"
else
  bad "cursor user rule missing — ~/.cursor/rules/1config.mdc (run setup.sh)"
fi
# Antigravity CLI has no link. It loads the canonical file through one entry in
# its rules manifest (setup step 1d). It also adds together every global rules
# file it finds, so any of the four standalone ones is a second copy or a second
# source: a link to the canonical file doubles the rules in $HOME, and its /learn
# command writes real ones. The generated local override is the one file allowed
# under rules/.
_agy_man="$HOME/.gemini/config/rules.json"
if _agy_why="$(python3 "$HOOKS/agy-config.py" manifest-check "$_agy_man" --canon "$CANON" 2>&1)"; then
  ok "antigravity rules manifest names the canonical file once"
else
  bad "antigravity rules manifest: ${_agy_why:-check failed} (run setup.sh)"
fi
_agy_extra=""
for _f in "$HOME/.gemini/AGENTS.md" "$HOME/.gemini/GEMINI.md" "$HOME/.gemini/config/AGENTS.md" "$HOME/.gemini/config/GEMINI.md"; do
  if [ -e "$_f" ] || [ -L "$_f" ]; then
    _agy_extra="$_agy_extra ${_f/#$HOME/\~}"
  fi
done
for _f in "$HOME"/.gemini/config/rules/*.md; do
  [ -e "$_f" ] || continue
  [ "$(basename "$_f")" = 1config-local.md ] || _agy_extra="$_agy_extra ${_f/#$HOME/\~}"
done
if [ -z "$_agy_extra" ]; then
  ok "antigravity has no global rules file beside the manifest entry"
else
  bad "antigravity loads global rules that are not the manifest entry:$_agy_extra — move what you want into ~/.agents/AGENTS.md, then delete the file"
fi
# Tool memory stays off (Memory policy). Antigravity CLI has no switch for it and
# no store on disk at 1.5.20, but its binary carries a "Knowledge Items" system
# that writes one. A folder with such a name under the CLI's own directory means
# a store appeared: a person looks at it, as with a stray rules file.
_agy_store=""
for _f in "$HOME"/.gemini/antigravity-cli/*; do
  case "$(basename "$_f" | tr '[:upper:]' '[:lower:]')" in
    *knowledge*|*memor*) _agy_store="$_agy_store ${_f/#$HOME/\~}" ;;
  esac
done
if [ -z "$_agy_store" ]; then
  ok "antigravity has no knowledge or memory store on disk"
else
  bad "antigravity wrote a knowledge or memory store:$_agy_store — read it, move what you want into AGENTS.md, then delete it"
fi
fi  # machine

# --- hooks installed copies must match source byte-for-byte ----------------
echo "[installed guards vs hooks/]"
if machine; then
if [ -f "$HOOKS/check-links.sh" ] && [ -f "$GUARD_DIR/check-links.sh" ]; then
  if cmp -s "$HOOKS/check-links.sh" "$GUARD_DIR/check-links.sh"; then
    ok "symlink guard matches hooks/check-links.sh"
  else
    bad "symlink guard DRIFT — $GUARD_DIR/check-links.sh ≠ hooks/ (run setup.sh)"
  fi
else
  bad "symlink guard install missing (run setup.sh)"
fi
if [ -f "$HOOKS/check-claude-memory.sh" ] && [ -f "$MEM_GUARD_DIR/check-memory.sh" ]; then
  if cmp -s "$HOOKS/check-claude-memory.sh" "$MEM_GUARD_DIR/check-memory.sh"; then
    ok "memory guard matches hooks/check-claude-memory.sh"
  else
    bad "memory guard DRIFT — $MEM_GUARD_DIR/check-memory.sh ≠ hooks/ (run setup.sh)"
  fi
else
  bad "memory guard install missing (run setup.sh)"
fi
if [ -e "$GUARD_DIR/merge-strays.sh" ]; then
  bad "the retired stray-merge script is still installed at $GUARD_DIR/merge-strays.sh (run setup.sh)"
else
  ok "no retired stray-merge script is installed"
fi
fi  # machine

# --- tool updater installed copies must match source byte-for-byte ---------
echo "[updater vs source]"
if [ -d "$UPD_SRC" ]; then
  for s in boot-check.sh update-apps.sh on-resume.sh refresh-inventory.py; do
    if ! machine; then
      :
    elif [ -f "$UPD_SRC/$s" ] && [ -f "$UPD_DIR/$s" ]; then
      if cmp -s "$UPD_SRC/$s" "$UPD_DIR/$s"; then
        ok "updater $s matches source"
      else
        bad "updater DRIFT — $UPD_DIR/$s ≠ updater/ (run setup.sh)"
      fi
    else
      bad "updater install missing: $UPD_DIR/$s (run setup.sh)"
    fi
  done
  SHIM_SRC="$UPD_SRC/system-sleep-shim.sh"
  SHIM_DST="/usr/lib/systemd/system-sleep/ai-terminal-tools-update-resume.sh"
  [ -x "$SHIM_SRC" ] && ok "updater system-sleep-shim.sh present + executable" || bad "updater system-sleep-shim.sh missing/not executable"
  if ! machine; then
    :
  elif [ -f "$SHIM_DST" ]; then
    [ -x "$SHIM_DST" ] && ok "systemd resume shim executable" || bad "systemd resume shim is not executable"
    [ "$(stat -c '%U:%G' "$SHIM_DST" 2>/dev/null)" = "root:root" ] \
      && ok "systemd resume shim root-owned" || bad "systemd resume shim is not root:root"
    cmp -s "$SHIM_SRC" "$SHIM_DST" \
      && ok "systemd resume shim matches source" \
      || bad "systemd resume shim DRIFT — refresh with sudo install (see SETUP.md §7c)"
  else
    info "systemd resume shim not installed (optional): sudo install -o root -g root -m 0755 ~/.agents/updater/system-sleep-shim.sh /usr/lib/systemd/system-sleep/ai-terminal-tools-update-resume.sh"
  fi

  # A token GitHub refuses must not be used: every call would fail with 401 where an
  # unauthenticated one works. Stub gh and curl sit in a scratch home; no network.
  _tk="$(mktemp -d -p "$VTMP")"
  mkdir -p "$_tk/.local/bin" "$_tk/.config/github"
  cat > "$_tk/.local/bin/gh" <<'EOF'
#!/bin/sh
[ "$1 $2" = "auth token" ] || exit 1
[ -n "${STUB_GH_TOKEN:-}" ] || exit 1
printf '%s\n' "$STUB_GH_TOKEN"
EOF
  cat > "$_tk/.local/bin/curl" <<'EOF'
#!/bin/sh
# Answers the rate_limit probe only: 401 for a token named in STUB_DEAD, else STUB_CODE or 200.
tok=""
for a in "$@"; do
  case "$a" in "Authorization: Bearer "*) tok="${a#Authorization: Bearer }" ;; esac
done
case " ${STUB_DEAD:-} " in
  *" $tok "*) printf '401' ;;
  *) printf '%s' "${STUB_CODE:-200}" ;;
esac
EOF
  chmod +x "$_tk/.local/bin/gh" "$_tk/.local/bin/curl"
  _tksrc() { env -i HOME="$_tk" PATH=/usr/bin:/bin "$@" bash "$UPD_SRC/update-apps.sh" --token-source 2>/dev/null || true; }
  _t1="$(_tksrc STUB_GH_TOKEN=tok-live)"
  _t2="$(_tksrc STUB_GH_TOKEN=tok-dead STUB_DEAD=tok-dead)"
  printf 'tok-file\n' > "$_tk/.config/github/token"
  _t3="$(_tksrc STUB_GH_TOKEN=tok-dead STUB_DEAD=tok-dead)"
  _t4="$(_tksrc GITHUB_TOKEN=tok-env STUB_GH_TOKEN=tok-live STUB_DEAD=tok-env)"
  _t5="$(_tksrc STUB_GH_TOKEN=tok-live STUB_CODE=000)"
  if [ "$_t1" = "source=gh refused=-" ] && [ "$_t2" = "source=none refused=gh" ] \
     && [ "$_t3" = "source=file refused=gh" ] && [ "$_t4" = "source=gh refused=env-GITHUB_TOKEN" ] \
     && [ "$_t5" = "source=gh refused=-" ] \
     && [ -z "$(find "$_tk" -name '*.log' -o -name '.update.lock' | head -n 1)" ]; then
    ok "updater skips a GitHub token that gets a 401, falls back to the next source, and keeps one it cannot ask about"
  else
    bad "updater token choice wrong: live='$_t1' dead='$_t2' dead+file='$_t3' dead-env='$_t4' offline='$_t5'"
  fi

  # Exercise user/home discovery and systemd-run arguments without scheduling a unit.
  # The home is a scratch one with its own on-resume.sh, so the smoke does not
  # depend on what this machine has installed.
  _rstmp="$(mktemp -d -p "$VTMP")"
  _rslog="$_rstmp/systemd-run.args"
  _rshome="$_rstmp/home"
  mkdir -p "$_rshome/cron-jobs/ai-terminal-tools-update-on-boot"
  printf '#!/bin/sh\nexit 0\n' > "$_rshome/cron-jobs/ai-terminal-tools-update-on-boot/on-resume.sh"
  chmod +x "$_rshome/cron-jobs/ai-terminal-tools-update-on-boot/on-resume.sh"
  printf '#!/bin/sh\nprintf "%%s\\n" "$@" > "$SYSTEMD_RUN_LOG"\n' > "$_rstmp/systemd-run"
  printf '#!/bin/sh\nprintf "%%s\\n" "%s"\n' "$(id -u) $(id -un) no active" > "$_rstmp/loginctl"
  printf '#!/bin/sh\nprintf "%%s\\n" "%s:x:%s:%s::%s:/bin/sh"\n' \
    "$(id -un)" "$(id -u)" "$(id -g)" "$_rshome" > "$_rstmp/getent"
  chmod +x "$_rstmp/systemd-run" "$_rstmp/loginctl" "$_rstmp/getent"
  _rc=0
  AI_UPDATE_DELAY=1s SYSTEMD_RUN="$_rstmp/systemd-run" LOGINCTL="$_rstmp/loginctl" \
    GETENT="$_rstmp/getent" SYSTEMD_RUN_LOG="$_rslog" \
    sh "$SHIM_SRC" post suspend >/dev/null 2>&1 || _rc=$?
  if [ "$_rc" -eq 0 ] \
      && grep -q -- "--uid=$(id -un)" "$_rslog" \
      && grep -q -- "--setenv=HOME=$_rshome" "$_rslog" \
      && grep -q -- "$_rshome/cron-jobs/ai-terminal-tools-update-on-boot/on-resume.sh" "$_rslog"; then
    ok "resume shim schedules updater with explicit user + home"
  else
    bad "resume shim user/home scheduling smoke failed (exit $_rc)"
  fi
  printf '#!/bin/sh\nexit 7\n' > "$_rstmp/systemd-run"
  _rc=0
  AI_UPDATE_DELAY=1s SYSTEMD_RUN="$_rstmp/systemd-run" LOGINCTL="$_rstmp/loginctl" \
    GETENT="$_rstmp/getent" sh "$SHIM_SRC" post suspend >/dev/null 2>&1 || _rc=$?
  [ "$_rc" -eq 1 ] && ok "resume shim propagates scheduling failure" \
                    || bad "resume shim masked scheduling failure (exit $_rc)"
  rm -rf "$_rstmp"
else
  bad "updater/ source missing (copy ~/.agents fully)"
fi

# --- gpg unlock hooks --------------------------------------------------------
echo "[gpg hooks]"
# Whether the signing key on this machine is stored under a passphrase
# (docs/DECISIONS.md, "Signing: the same key, with no passphrase"). A key that
# has one is an INFO, not a fault: gpg then asks for it, and nothing here stores it.
# Field 8 of KEYINFO is P (under a passphrase) or C (in the clear). A test
# signature cannot tell the two apart, because a cached passphrase signs too.
if machine && command -v gpg-connect-agent >/dev/null 2>&1; then
  _sk_key="$(bash "$HOOKS/gpg-signing-key.sh" 2>/dev/null || true)"
  _sk_clear=0
  _sk_any=0
  _sk_stub=0
  if [ -n "$_sk_key" ]; then
    gpg --batch --with-colons --list-secret-keys "$_sk_key" 2>/dev/null | awk -F: '$1 == "sec" && $15 == "#" { f = 1 } END { exit f ? 0 : 1 }' && _sk_stub=1
    while IFS= read -r _sk_grip; do
      [ -n "$_sk_grip" ] || continue
      _sk_any=1
      [ "$(gpg-connect-agent "keyinfo $_sk_grip" /bye 2>/dev/null | awk '$2 == "KEYINFO" { print $8 }')" = "C" ] && _sk_clear=1
    done < <(gpg --batch --with-colons --with-keygrip --list-secret-keys "$_sk_key" 2>/dev/null \
      | awk -F: '$1 == "sec" || $1 == "ssb" { want = ($12 ~ /s/ && $15 != "#") } $1 == "grp" && want { print $10; want = 0 }')
  fi
  if [ "$_sk_any" = 1 ] && [ "$_sk_clear" = 1 ] && [ "$_sk_stub" = 1 ]; then
    ok "this machine signs with a subkey that has no passphrase, and the primary secret key is not here"
  elif [ "$_sk_any" = 1 ] && [ "$_sk_clear" = 1 ]; then
    ok "the signing key on this machine has no passphrase: it signs with no unlock step"
  elif [ "$_sk_any" = 1 ]; then
    info "the signing key here is under a passphrase: gpg asks for it at a commit, unless gpg-agent holds it"
  fi
fi
if [ -x "$HOOKS/gpg-signing-key.sh" ] && [ -x "$HOOKS/gpg-sign-check.sh" ]; then
  ok "gpg-signing-key.sh and gpg-sign-check.sh present + executable"
else
  bad "a signing helper is missing or not executable (run setup.sh)"
fi
# The unlock machinery (four hooks and a vendored D-Bus library) was removed on
# 2026-11-21. It must not come back by a restore or a merge, and no file that an
# agent or a person follows may still send them to it. setup.sh, uninstall.sh,
# and the panel name the old wrapper only to undo it on a machine that has it,
# and the stranger install test names it to rehearse that undo.
_retired_left=""
for _rf in hooks/gpg-agent-unlock.sh hooks/gpg-store-passphrase.sh hooks/gpg-keyring.py hooks/gpg-git.sh; do
  [ -e "$AGENTS_HOME/$_rf" ] && _retired_left="$_retired_left $_rf"
done
# vendor/ counts only when it holds a real file. After a pull, the byte-code
# cache of the deleted library is still there until setup.sh has run: that is
# a leftover, and calling it "the machinery is back" failed a healthy machine.
if [ -d "$AGENTS_HOME/vendor" ] \
   && [ -n "$(find "$AGENTS_HOME/vendor" -type f ! -name '*.pyc' -print -quit 2>/dev/null)" ]; then
  _retired_left="$_retired_left vendor"
fi
if git -C "$AGENTS_HOME" rev-parse --git-dir >/dev/null 2>&1; then
  _retired_named="$(git -C "$AGENTS_HOME" grep -l -e 'gpg-agent-unlock' -e 'gpg-store-passphrase' -e 'gpg-keyring\.py' -e 'gpg-git\.sh' -e 'jeepney' -- . \
    ':!docs' ':!verify.sh' ':!setup.sh' ':!uninstall.sh' ':!SETUP.md' ':!omarchy-plugin/firstintegral.1config/bin/usage.py' \
    ':!omarchy-plugin/firstintegral.1config/README.md' ':!hooks/stranger-install-test.sh' 2>/dev/null | tr '\n' ' ' || true)"
else
  _retired_named=""
fi
if [ -z "$_retired_left" ] && [ -z "$_retired_named" ]; then
  ok "the retired unlock hooks and vendor/ are gone, and no rule or script still names them"
else
  bad "the retired unlock machinery is back, or still named:${_retired_left} ${_retired_named}"
fi
if machine; then
_gp="$(git config --global --get gpg.program 2>/dev/null || true)"
case "$_gp" in
  *gpg-git.sh) bad "git gpg.program still points at the retired hooks/gpg-git.sh: commits cannot be signed (run setup.sh)" ;;
  *) ok "git gpg.program is not the retired wrapper (${_gp:-unset: git calls gpg itself})" ;;
esac
_sc_rc=0
bash "$HOOKS/gpg-sign-check.sh" >/dev/null 2>&1 || _sc_rc=$?
case "$_sc_rc" in
  0) ok "a commit signs here with no prompt" ;;
  1) info "the signing key needs its passphrase: gpg will ask at the next commit" ;;
  *) info "no signing key on this machine yet (the preflight names the fix)" ;;
esac
fi  # machine
_wf="$HOOKS/github-web-flow.asc"
_wf_fpr="968479A1AFF927E37D1A566BB5690EEEBB952194"
# A scratch home: reading a key file must not create ~/.gnupg on a machine that has none.
mkdir -p -m 700 "$VTMP/gnupg-show"
if [ -f "$_wf" ] && GNUPGHOME="$VTMP/gnupg-show" gpg --batch --show-keys --with-colons "$_wf" 2>/dev/null | has "$_wf_fpr"; then
  ok "hooks/github-web-flow.asc has GitHub web-flow fingerprint $_wf_fpr"
else
  bad "hooks/github-web-flow.asc missing GitHub web-flow fingerprint $_wf_fpr"
fi
if machine; then
if gpg --list-keys --with-colons "$_wf_fpr" 2>/dev/null | has "$_wf_fpr" \
   && ! gpg --export-ownertrust 2>/dev/null | has "^$_wf_fpr:"; then
  ok "GitHub web-flow public key is in the keyring, and no ownertrust is set on it"
else
  bad "GitHub web-flow public key missing from keyring (run setup.sh), or someone set ownertrust on it"
fi
fi  # machine
if [ -d "$BD" ]; then
  _gpg_call="$(awk '/^main\(\)/{m=1} m && /check_gpg_sign/{print NR; exit}' "$BD/dashboard.sh")"
  _upd_call="$(awk '/^main\(\)/{m=1} m && /check_tool_updates/{print NR; exit}' "$BD/dashboard.sh")"
  if [ -n "$_gpg_call" ] && [ -n "$_upd_call" ] && [ "$_gpg_call" -lt "$_upd_call" ]; then
    ok "boot dashboard unlocks gpg before slow tool-update wait"
  else
    bad "boot dashboard still runs gpg unlock after tool updates (pinentry race)"
  fi
fi

# --- brain self-sync (boot dashboard pulls ~/.agents to match 1config) ------
echo "[brain sync]"
if [ -x "$HOOKS/brain-sync.sh" ]; then
  # Fast-forward only and the BRAIN_REMOTE check are run in hooks/trust-test.sh.
  # keep: a passphrase prompt cannot be run without a terminal, so the option is read.
  grep -q 'BatchMode=yes' "$HOOKS/brain-sync.sh" \
    && ok "brain-sync never prompts (ssh BatchMode)" \
    || bad "brain-sync can hang on an ssh passphrase prompt at boot"
else
  bad "hooks/brain-sync.sh missing"
fi

# The signature gate and the login pull, against commits that are signed for real.
if [ -x "$HOOKS/verify-incoming.sh" ] && [ -x "$HOOKS/brain-sync.sh" ] && [ -n "$_k1" ] && [ -n "$_k2" ]; then
  fixture_env_on
  # _gate REPO BASE TIP [VAR=VALUE ...]  — exit code in _rc, output in gate.out
  _gate() {
    local repo="$1" base="$2" tip="$3"
    shift 3
    _rc=0
    env GNUPGHOME="$_gh" BRAIN_SIGNERS_FILE="$VTMP/brain-signers" "$@" \
      bash "$HOOKS/verify-incoming.sh" "$repo" "$base" "$tip" >"$VTMP/gate.out" 2>&1 || _rc=$?
  }
  _gr="$(mktemp -d -p "$VTMP")"
  git init -q -b main "$_gr"
  _fx_commit "$_gr" "$_k1" base
  _g0="$(git -C "$_gr" rev-parse HEAD)"
  _fx_commit "$_gr" "$_k1" listed
  _g1="$(git -C "$_gr" rev-parse HEAD)"
  _fx_commit "$_gr" - unsigned
  _g2="$(git -C "$_gr" rev-parse HEAD)"
  _fx_commit "$_gr" "$_k2" unlisted
  _g3="$(git -C "$_gr" rev-parse HEAD)"
  _gate "$_gr" "$_g0" "$_g1"
  [ "$_rc" -eq 0 ] && [ ! -s "$VTMP/gate.out" ] \
    && ok "gate accepts a commit signed by a listed key" \
    || bad "gate refused a listed signer (exit $_rc)"
  _gate "$_gr" "$_g1" "$_g2"
  [ "$_rc" -eq 6 ] && grep -q 'is unsigned' "$VTMP/gate.out" \
    && ok "gate refuses an unsigned commit (exit 6)" \
    || bad "gate took an unsigned commit (exit $_rc)"
  _gate "$_gr" "$_g2" "$_g3"
  [ "$_rc" -eq 6 ] && grep -q 'not in BRAIN_SIGNERS' "$VTMP/gate.out" \
    && ok "gate refuses a good signature from an unlisted key (exit 6)" \
    || bad "gate took an unlisted signer (exit $_rc)"
  _gate "$_gr" "$_g2" "$_g3" GITHUB_WEB_FLOW_FILE="$VTMP/web-flow-fixture.asc"
  [ "$_rc" -eq 5 ] && grep -q 'web-flow' "$VTMP/gate.out" \
    && ok "gate names a web-flow commit and leaves it (exit 5)" \
    || bad "gate did not classify a web-flow commit (exit $_rc)"
  _gate "$_gr" "$_g1" "$_g3" GITHUB_WEB_FLOW_FILE="$VTMP/web-flow-fixture.asc"
  [ "$_rc" -eq 6 ] && grep -q 'is unsigned' "$VTMP/gate.out" \
    && ok "an unsigned commit outranks a web-flow one (exit 6)" \
    || bad "gate reported a mixed range as web-flow only (exit $_rc)"
  _gate "$_gr" "$_g2" "$_g3" GPG_SIGNING_KEY="$_k2"
  [ "$_rc" -eq 0 ] && ok "gate accepts this machine's own signing key" \
                   || bad "gate refused the local signing key (exit $_rc)"
  : > "$VTMP/no-signers"
  _gate "$_gr" "$_g0" "$_g1" BRAIN_SIGNERS_FILE="$VTMP/no-signers"
  [ "$_rc" -eq 6 ] && grep -q 'no signer is listed' "$VTMP/gate.out" \
    && ok "gate fails closed when no signer is listed (exit 6)" \
    || bad "gate passed with an empty signer list (exit $_rc)"
  git -C "$_gr" reset -q --hard "$_g1"
  git -C "$_gr" checkout -q -b side
  _fx_commit "$_gr" - "unsigned on a side branch"
  git -C "$_gr" checkout -q main
  GNUPGHOME="$_gh" git -C "$_gr" -c user.signingkey="$_k1" merge -q --no-ff -S -m "signed merge" side
  _gate "$_gr" "$_g1" "$(git -C "$_gr" rev-parse HEAD)"
  [ "$_rc" -eq 0 ] && ok "a signed merge vouches for its side branch (first-parent walk)" \
                   || bad "gate walked into a side branch (exit $_rc)"

  # Login pull. origin is a bare repo that the fixture brain's own BRAIN_REMOTE lists.
  _bsroot="$(mktemp -d -p "$VTMP")"
  git init -q --bare -b main "$_bsroot/origin.git"
  git init -q -b main "$_bsroot/seed"
  git -C "$_bsroot/seed" remote add origin "$_bsroot/origin.git"
  _fx_commit "$_bsroot/seed" "$_k1" seed
  git -C "$_bsroot/seed" push -q origin main
  git clone -q "$_bsroot/origin.git" "$_bsroot/brain"
  printf '%s\n' "$_bsroot/origin.git" > "$_bsroot/brain/BRAIN_REMOTE"
  printf '%s\n' BRAIN_REMOTE > "$_bsroot/brain/.git/info/exclude"
  _bsync() {
    _rc=0
    env AGENTS_HOME="$_bsroot/brain" GNUPGHOME="$_gh" BRAIN_SIGNERS_FILE="$VTMP/brain-signers" "$@" \
      bash "$HOOKS/brain-sync.sh" >"$VTMP/bsync.out" 2>&1 || _rc=$?
  }
  _bs_head() { git -C "$_bsroot/brain" rev-parse HEAD; }
  _fx_commit "$_bsroot/seed" "$_k1" "signed update"
  git -C "$_bsroot/seed" push -q origin main
  _bsync
  [ "$_rc" -eq 0 ] && grep -q 'fast-forwarded 1 commit' "$VTMP/bsync.out" \
    && [ "$(_bs_head)" = "$(git -C "$_bsroot/origin.git" rev-parse main)" ] \
    && ok "login pull fast-forwards over a commit signed by a listed key" \
    || bad "login pull refused a listed signer (exit $_rc)"
  _fx_commit "$_bsroot/seed" "$_k2" "made on the web"
  git -C "$_bsroot/seed" push -q origin main
  _before="$(_bs_head)"
  _bsync GITHUB_WEB_FLOW_FILE="$VTMP/web-flow-fixture.asc"
  [ "$_rc" -eq 5 ] && [ "$(_bs_head)" = "$_before" ] \
    && ok "login pull leaves a web-flow commit for a manual pull (exit 5)" \
    || bad "login pull took a web-flow commit (exit $_rc)"
  _bsync
  [ "$_rc" -eq 6 ] && [ "$(_bs_head)" = "$_before" ] \
    && ok "login pull refuses an unlisted signer (exit 6)" \
    || bad "login pull took an unlisted signer (exit $_rc)"
  git -C "$_bsroot/brain" merge -q --ff-only origin/main
  _fx_commit "$_bsroot/seed" - "unsigned push"
  git -C "$_bsroot/seed" push -q origin main
  _before="$(_bs_head)"
  _bsync
  [ "$_rc" -eq 6 ] && grep -q 'is unsigned' "$VTMP/bsync.out" && [ "$(_bs_head)" = "$_before" ] \
    && ok "login pull refuses an unsigned push (exit 6)" \
    || bad "login pull took an unsigned push (exit $_rc)"
  fixture_env_off
else
  bad "signature gate fixtures did not run (gpg, verify-incoming.sh, or brain-sync.sh missing)"
fi
run_fixtures "$HOOKS/trust-test.sh"
# The key file and the list name the same keys: a listed signer with no key in
# the file cannot be checked on a new machine, and a key in the file that is
# not listed has no business there.
mkdir -p -m 700 "$VTMP/gnupg-show"
_sa_listed="$(grep -oE '^[0-9A-Fa-f]{40}' "$AGENTS_HOME/BRAIN_SIGNERS" 2>/dev/null | tr '[:lower:]' '[:upper:]' | sort -u | tr '\n' ' ')"
_sa_shipped="$(GNUPGHOME="$VTMP/gnupg-show" gpg --batch --show-keys --with-colons "$AGENTS_HOME/BRAIN_SIGNERS.asc" 2>/dev/null \
  | awk -F: '$1 == "pub" { p = 1; next } p && $1 == "fpr" { print $10; p = 0 }' | sort -u | tr '\n' ' ')"
if [ -n "$_sa_listed" ] && [ "$_sa_listed" = "$_sa_shipped" ]; then
  ok "BRAIN_SIGNERS.asc holds the public key of every listed signer, and no other key"
else
  bad "BRAIN_SIGNERS.asc and BRAIN_SIGNERS name different keys (listed: ${_sa_listed:-none} shipped: ${_sa_shipped:-none})"
fi
if [ -f "$AGENTS_HOME/BRAIN_SIGNERS" ] \
   && grep -qE '^[0-9A-Fa-f]{40}[[:space:]]*$' "$AGENTS_HOME/BRAIN_SIGNERS"; then
  ok "BRAIN_SIGNERS lists at least one fingerprint"
else
  bad "BRAIN_SIGNERS missing or lists no fingerprint — a login pull on a second machine has no trusted signer"
fi
if [ -d "$BD" ] && [ -f "$BD/dashboard.sh" ]; then
  grep -q 'check_brain_sync' "$BD/dashboard.sh" \
    && ok "boot dashboard checks brain sync" \
    || bad "boot dashboard does not check brain sync (local can drift behind 1config)"
  _bs_call="$(awk '/^main\(\)/{m=1} m && /check_brain_sync/{print NR; exit}' "$BD/dashboard.sh")"
  _vr_call="$(awk '/^main\(\)/{m=1} m && /check_verify/{print NR; exit}' "$BD/dashboard.sh")"
  if [ -n "$_bs_call" ] && [ -n "$_vr_call" ] && [ "$_bs_call" -lt "$_vr_call" ]; then
    ok "boot dashboard syncs brain before verify"
  else
    bad "boot dashboard does not sync brain before verify"
  fi
  _su_call="$(awk '/^main\(\)/{m=1} m && /check_setup_after_ff/{print NR; exit}' "$BD/dashboard.sh")"
  _upd_for_setup="$(awk '/^main\(\)/{m=1} m && /check_tool_updates/{print NR; exit}' "$BD/dashboard.sh")"
  if [ -n "$_su_call" ] && [ -n "$_upd_for_setup" ] && [ -n "$_vr_call" ] \
     && [ "$_upd_for_setup" -lt "$_su_call" ] && [ "$_su_call" -lt "$_vr_call" ]; then
    ok "boot dashboard installs after a fast-forward, before verify"
  else
    bad "boot dashboard must run setup after tool updates and before verify"
  fi
  if bash "$BD/dashboard.sh" --setup-gate-selftest; then
    ok "boot dashboard setup gate is fast-forward only"
  else
    bad "boot dashboard setup gate selftest failed"
  fi
  # Column-0 brace ends the function. Inner braces are indented.
  if awk '
    /^check_setup_after_ff\(\)/ { inside=1; next }
    inside && /^}/ { exit }
    inside && /setup\.sh/ { saw_setup=1 }
    inside && /sync\.sh/ { saw_sync=1 }
    END { exit (saw_setup && !saw_sync) ? 0 : 1 }
  ' "$BD/dashboard.sh"; then
    ok "boot dashboard setup row runs setup.sh and not sync.sh"
  else
    bad "boot dashboard setup row must run setup.sh and must not run sync.sh"
  fi
  _notes_call="$(awk '/^main\(\)/{m=1} m && /check_notes_clone/{print NR; exit}' "$BD/dashboard.sh")"
  if [ -n "$_su_call" ] && [ -n "$_notes_call" ] && [ -n "$_vr_call" ] \
     && [ "$_su_call" -lt "$_notes_call" ] && [ "$_notes_call" -lt "$_vr_call" ] \
     && grep -q 'notes-sync.sh' "$BD/dashboard.sh" \
     && awk '
       /^check_notes_clone\(\)/ { inside=1; next }
       inside && /^}/ { exit }
       inside && /notes-sync\.sh/ { saw=1 }
       END { exit saw ? 0 : 1 }
     ' "$BD/dashboard.sh"; then
    ok "boot dashboard clones machine-notes every login"
  else
    bad "boot dashboard does not clone machine-notes every login"
  fi
  if bash "$BD/dashboard.sh" --slip-selftest; then
    ok "boot dashboard close slip records warn/fail and writes CLEAN"
  else
    bad "boot dashboard close-slip selftest failed"
  fi
  # `out=$(cmd) || true` then `rc=$?` is always 0. A failed sync must stay a warn.
  if awk '
    /^check_brain_sync\(\)|^check_dots_sync\(\)/ { inside=1 }
    inside && /^}/ { inside=0 }
    inside && /out=/ && /\|\| true/ { bad=1 }
    END { exit bad ? 1 : 0 }
  ' "$BD/dashboard.sh"; then
    ok "boot dashboard keeps brain and dots sync exit codes"
  else
    bad "boot dashboard swallows a sync exit code with || true"
  fi
  if grep -q 'opentabletdriver' "$BD/dashboard.sh" "$BD/README.md"; then
    bad "boot dashboard still describes omarchy-dots exit 5 as opentabletdriver"
  else
    ok "boot dashboard omarchy-dots exit 5 is the sync.sh line"
  fi
  # Exit 5 must name the diverged files and both fixes, not just "resolve by hand".
  if grep -q 'keep: copy the live files' "$BD/dashboard.sh" \
     && grep -q 'overwrites the local edits' "$BD/dashboard.sh" \
     && grep -qE 'local edit|changed on both sides' "$BD/dashboard.sh"; then
    ok "boot dashboard exit 5 lists diverged files and both ways out"
  else
    bad "boot dashboard exit 5 must list diverged files and both ways out"
  fi
fi
if [ -x "$HOOKS/close-slip.sh" ] && bash "$HOOKS/close-slip.sh" --selftest; then
  ok "close-slip.sh drops a resolved row and leaves the others"
else
  bad "close-slip.sh missing or selftest failed"
fi
# The check lives above the summary, so only the summary's own calls count.
if awk '
  /^# --- summary/ { inside=1 }
  inside && /_slip clear ecosystem/ { saw_clear=1 }
  inside && /_slip set fail ecosystem/ { saw_set=1 }
  END { exit (saw_clear && saw_set) ? 0 : 1 }
' "$AGENTS_HOME/verify.sh" \
   && grep -q 'close-slip.sh" clear setup ecosystem' "$AGENTS_HOME/setup.sh"; then
  ok "verify and setup update the close slip for the rows they re-check"
else
  bad "verify.sh or setup.sh does not update the close slip"
fi

# --- flag names (must not reintroduce bare NEEDS-MERGE as the live flag) ---
echo "[flag names]"
for pair in \
  "$HOOKS/check-links.sh:NEEDS-SYMLINK-MERGE" \
  "$HOOKS/check-claude-memory.sh:NEEDS-MEMORY-MERGE" \
  "$RULES:NEEDS-SYMLINK-MERGE" \
  "$RULES:NEEDS-MEMORY-MERGE" \
  "$SETUP:NEEDS-SYMLINK-MERGE" \
  "$SETUP:NEEDS-MEMORY-MERGE"
do
  file="${pair%%:*}"
  needle="${pair##*:}"
  if grep -qF "$needle" "$file" 2>/dev/null; then
    ok "$needle present in $(_docname "$file")"
  else
    bad "$needle missing from $(_docname "$file")"
  fi
done
# Live FLAG= assignment must use the new names (legacy migration lines may still say NEEDS-MERGE)
for f in "$HOOKS/check-links.sh" "$HOOKS/check-claude-memory.sh"; do
  if grep -E '^\s*FLAG=' "$f" | has 'NEEDS-SYMLINK-MERGE\|NEEDS-MEMORY-MERGE'; then
    ok "FLAG= uses new name in $(basename "$f")"
  else
    bad "FLAG= still wrong in $f"
  fi
done

# --- machine-local inventory (must not live in SETUP.md) -------------------
echo "[SETUP inventory]"
if grep -q 'TOOL_INVENTORY_START' "$SETUP"; then
  bad "SETUP.md still pins live CLI versions (belongs in gitignored inventory.local.md)"
else
  ok "SETUP.md does not pin live CLI versions"
fi
if grep -q '^inventory.local.md$' "$AGENTS_HOME/.gitignore"; then
  ok "inventory.local.md is gitignored"
else
  bad "inventory.local.md missing from .gitignore"
fi
if grep -q '^boot-dashboard/close-slip.txt$' "$AGENTS_HOME/.gitignore"; then
  ok "boot-dashboard/close-slip.txt is gitignored"
else
  bad "boot-dashboard/close-slip.txt missing from .gitignore"
fi
INV_REFRESH="$UPD_SRC/refresh-inventory.py"
if [ -f "$INV_REFRESH" ] && INV_REFRESH="$INV_REFRESH" python3 -c 'import os; p=os.environ["INV_REFRESH"]; compile(open(p, encoding="utf-8").read(), p, "exec")' 2>/dev/null; then
  if python3 "$INV_REFRESH" --self-test >/dev/null; then
    ok "inventory resolver: login PATH wins, vendor-dir fallback, no stderr versions"
  else
    bad "refresh-inventory.py --self-test failed"
  fi
  _invtmp="$(mktemp -p "$VTMP")"
  _invhome="$(mktemp -d -p "$VTMP")"
  _inv_rc=0
  # A scratch home: the refresh looks for the tools there and starts none of this machine's.
  _inv_run() { env HOME="$_invhome" INVENTORY_MD="$_invtmp" INVENTORY_SOURCE=verify python3 "$INV_REFRESH" >/dev/null 2>&1; }
  _inv_run || _inv_rc=$?
  if [ "$_inv_rc" -eq 0 ]; then
    _inv_before="$(sha256sum "$_invtmp" | cut -d' ' -f1)"
    _inv_run || _inv_rc=$?
    _inv_after="$(sha256sum "$_invtmp" | cut -d' ' -f1)"
    [ "$_inv_rc" -eq 0 ] && [ "$_inv_before" = "$_inv_after" ] \
      && ok "inventory refresh is byte-idempotent when versions are unchanged" \
      || bad "inventory refresh failed or dirtied inventory.local.md on a no-op run"
    INV_FILE="$_invtmp" python3 -c 'import os, pathlib; p=pathlib.Path(os.environ["INV_FILE"]); s=p.read_text(); p.write_text(s.replace("<!-- last refreshed:", "| Bogus Tool | 0.0.0 | x | x |\n<!-- last refreshed:", 1))'
    _inv_run || _inv_rc=$?
    if [ "$_inv_rc" -eq 0 ] && ! grep -q 'Bogus Tool' "$_invtmp"; then
      ok "inventory refresh replaces stale or extra rows exactly"
    else
      bad "inventory refresh left stale or extra rows"
    fi
  else
    bad "inventory refresh smoke failed (exit $_inv_rc)"
  fi
  rm -f "$_invtmp"
else
  bad "updater/refresh-inventory.py missing or invalid"
fi
# keep: three scripts must name one lock file, and only the updater's use of it
# is run (hooks/updater-test.sh). A second path in one of them would not fail there.
if grep -q '\$UPD_DIR/\.update\.lock' "$AGENTS_HOME/setup.sh" \
    && grep -q 'update_dir/\.update\.lock' "$AGENTS_HOME/sync.sh" \
    && grep -q 'LOCK="\$DIR/\.update\.lock"' "$UPD_SRC/update-apps.sh"; then
  ok "sync.sh, setup.sh, and the updater name the same lock file"
else
  bad "sync.sh, setup.sh, and the updater do not name the same lock file"
fi

# --- continue_project parity (SETUP must mention residue check) ------------
echo "[doc parity]"
if grep -q 'NEEDS-MEMORY-MERGE' "$SETUP" && grep -q 'continue_project' "$SETUP"; then
  ok "SETUP.md continue_project + memory flag documented"
else
  bad "SETUP.md missing continue_project / NEEDS-MEMORY-MERGE (drift from AGENTS.md)"
fi
if grep -qF 'GitHub is the news' "$RULES" && grep -qF 'GitHub is the news' "$SETUP" \
   && grep -qF 'Do not comment, react, post, push, or fast-forward during this fetch' "$RULES" \
   && grep -qF 'Do not comment, react, post, push, or fast-forward during this fetch' "$SETUP"; then
  ok "continue_project fetches live GitHub issues and pull requests"
else
  bad "continue_project live GitHub fetch missing from AGENTS.md or SETUP.md"
fi
if grep -qF 'A close or a comment by someone other than the logged-in user is a reply.' "$RULES" \
   && grep -qF 'A close or a comment by someone other than the logged-in user is a reply.' "$SETUP" \
   && grep -qF 'Speak every one of them, with no cap and no `N more` line.' "$RULES" \
   && grep -qF '**Replies** is every reply not marked `heard`, with no cap.' "$SETUP" \
   && ! grep -qF 'more replies in session_compact.md' "$RULES" \
   && ! grep -qF 'more replies in session_compact.md' "$SETUP" \
   && grep -qF 'Append `heard` only when the user said that number is heard.' "$RULES" \
   && grep -qF 'Append `heard` only when the user said that number is heard.' "$SETUP"; then
  ok "continue_project speaks maintainer replies"
else
  bad "continue_project reply rule missing from AGENTS.md or SETUP.md"
fi
if grep -qF 'Never reply on GitHub until the user has approved the draft in front of them.' "$RULES" \
   && grep -qF 'Never reply on GitHub until the user has approved the draft in front of them.' "$SETUP" \
   && grep -qF 'A maintainer merge that asks nothing stays quiet until the user asks.' "$RULES" \
   && grep -qF 'A maintainer merge that asks nothing stays quiet until the user asks.' "$SETUP"; then
  ok "GitHub replies wait for an approved draft"
else
  bad "draft-first GitHub reply rule missing from AGENTS.md or SETUP.md"
fi
if grep -qF '### Status card' "$RULES" \
   && grep -qF '### Status card' "$SETUP" \
   && grep -qF 'Do not read the rest of the compact aloud.' "$RULES" \
   && grep -qF 'Do not read the rest of the compact aloud.' "$SETUP" \
   && grep -qF 'Speak every line under `## Left to do`' "$RULES" \
   && grep -qF '**Left to do** is every line under that heading, in order.' "$SETUP" \
   && grep -qF 'every change the fetch found, one line each (who, and what moved), with no cap' "$RULES" \
   && grep -qF '**Since last time** is every change the fetch found, with no cap.' "$SETUP" \
   && ! grep -qF 'at most 3 change lines' "$RULES" \
   && ! grep -qF 'at most 3 change lines' "$SETUP" \
   && ! grep -qF 'Speak at most 5 lines' "$RULES" \
   && ! grep -qF 'at most 5 lines' "$SETUP" \
   && grep -qF '## How things are' "$TEMPLATE/session_compact.md" \
   && grep -qF '## Left to do' "$TEMPLATE/session_compact.md" \
   && grep -qF '## How things are' "$SETUP" \
   && grep -qF '## Left to do' "$SETUP" \
   && grep -qF 'status_card=how-left-replies-since-full' "$AGENTS_HOME/docs/DECISIONS.md" \
   && ! grep -qF '## Open issues / blockers' "$TEMPLATE/session_compact.md" \
   && ! grep -qF 'brief status (current state' "$RULES" \
   && ! grep -qF 'brief status (current state' "$SETUP"; then
  ok "continue and checkpoint speak the status card"
else
  bad "status card missing from AGENTS.md, SETUP.md, the compact template, or the ADR"
fi
if grep -qF '$HOME/Android/Sdk' "$RULES" && grep -qF '$HOME/Android/Sdk' "$SETUP" \
   && grep -qF '$HOME/Android/Sdk' "$AGENTS_HOME/README.md" \
   && grep -qF 'Never `$HOME/android-sdk`' "$RULES" \
   && grep -qF 'android_sdk_root=HOME-Android-Sdk' "$AGENTS_HOME/docs/DECISIONS.md" \
   && grep -qF 'If `$HOME/Android/Sdk` is absent, stop and name the path. Do not `mkdir` it. Do not run `sdkmanager`. Do not download command-line tools or platforms.' "$RULES" \
   && grep -qF 'If `$HOME/Android/Sdk` is absent, stop and name the path. Do not `mkdir` it. Do not run `sdkmanager`. Do not download command-line tools or platforms.' "$SETUP" \
   && grep -qF 'If `$HOME/Android/Sdk` is absent, stop and name the path. Do not `mkdir` it. Do not run `sdkmanager`. Do not download command-line tools or platforms.' "$AGENTS_HOME/README.md" \
   && grep -qF 'If `$HOME/Android/Sdk` is absent, stop and name the path. Do not `mkdir` it. Do not run `sdkmanager`. Do not download command-line tools or platforms.' "$AGENTS_HOME/docs/DECISIONS.md" \
   && ! grep -q 'sdkmanager' "$AGENTS_HOME/setup.sh"; then
  ok "android sdk root is \$HOME/Android/Sdk and a missing tree stops the agent"
else
  bad "android sdk root rule missing, the stop sentence drifted, or setup.sh mentions sdkmanager"
fi
if grep -q 'only agrees is noise' "$AGENTS_HOME/docs/DECISIONS.md" \
   && grep -q 'SOUL.md' "$AGENTS_HOME/docs/DECISIONS.md" \
   && grep -q 'personal heartbeat' "$AGENTS_HOME/docs/DECISIONS.md"; then
  ok "docs/DECISIONS.md records the OpenClaw habit ADR"
else
  bad "docs/DECISIONS.md missing the OpenClaw habit ADR"
fi
for f in "$RULES" "$SETUP"; do
  for needle in checkpoint_project writepaper_project explain_thing global_brain_update create_project '~/Projects/<name>' 'Tool parity' watch-stale.sh 'Preview / dev servers are not jobs' 'lake build' 'install-elan.sh' 'welcome.js' 'Herd boards' 'only agrees is noise' 'look for a maintained one' 'do not invent its contents' 'SOUL.md' 'daily diary' 'personal heartbeat' 'Red lines' 'Leaves the machine' 'opinionated default is on' 'BRAIN_REMOTE' 'local.json' 'This tree is **1config**' 'setup.sh --dry-run' 'uninstall.sh' 'verify.sh --repo' 'SECURITY.md'; do
    if grep -qF "$needle" "$f"; then
      ok "$needle present in $(_docname "$f")"
    else
      bad "$needle missing from $(_docname "$f")"
    fi
  done
done
if [ -x "$HOOKS/welcome.js" ]; then
  if command -v node >/dev/null 2>&1; then
    if node "$HOOKS/welcome.js" --self-test >/dev/null 2>&1; then
      ok "hooks/welcome.js executable and passes --self-test"
    else
      bad "hooks/welcome.js failed --self-test"
    fi
  elif [ -n "${CI:-}" ]; then
    bad "hooks/welcome.js --self-test cannot run in CI: node is missing"
  else
    info "hooks/welcome.js --self-test skipped: node is not installed"
  fi
else
  bad "hooks/welcome.js missing or not executable"
fi
if SETUP_MD="$SETUP" python3 - <<'PY'
import os, pathlib, re, sys
text = pathlib.Path(os.environ["SETUP_MD"]).read_text()
m = re.search(r"## 5c\. `checkpoint_project`(.*?)(?=\n## 5d\.)", text, re.S)
sys.exit(0 if m and "hooks/checkpoint.sh" in m.group(1) and "commit and push" in m.group(1) else 1)
PY
then
  ok "SETUP.md checkpoint_project includes checkpoint.sh commit/push step"
else
  bad "SETUP.md checkpoint_project omits its git half"
fi
if grep -qE '\[[0-9]+[a-z]?/[0-9]+\]' "$AGENTS_HOME/setup.sh"; then
  bad "setup.sh has stale fixed-total step banners"
else
  ok "setup.sh stage banners make no stale total-count claim"
fi
if grep -q 'user.name' "$RULES" && grep -q 'user.email' "$RULES" \
   && ! grep -qF 'math@brwsk.xyz' "$RULES" \
   && ! grep -qF 'math@brwsk.xyz' "$AGENTS_HOME/paper-template/main.tex"; then
  ok "paper author comes from git config, not a pinned personal email"
else
  bad "paper author still pinned to a personal email, or git-config rule missing"
fi
if [ -f "$AGENTS_HOME/LICENSE" ] && grep -q 'MIT License' "$AGENTS_HOME/LICENSE" \
   && grep -q 'Brusk Kawa Abdalla' "$AGENTS_HOME/LICENSE" \
   && grep -q 'FirstIntegral/1config' "$AGENTS_HOME/LICENSE"; then
  ok "MIT LICENSE credits the author and the repo"
else
  bad "LICENSE missing MIT notice, author, or repo credit"
fi
if grep -q '^local.json$' "$AGENTS_HOME/.gitignore" \
   && [ -f "$AGENTS_HOME/local.json.example" ] \
   && git -C "$AGENTS_HOME" check-ignore -q local.json \
   && ! git -C "$AGENTS_HOME" check-ignore -q local.json.example; then
  ok "local.json is gitignored; local.json.example is not"
else
  bad "local overlay is not gitignored, or local.json.example is missing"
fi
# local.json `caveman` reaches all five tools as one generated rule each.
# A scratch home proves write, re-level, and removal; then this machine is checked.
_lr="$HOOKS/local-rules.py"
if [ -f "$_lr" ] && python3 -m py_compile "$_lr" 2>/dev/null; then
  _lrh="$(mktemp -d -p "$VTMP")"
  mkdir -p "$_lrh/.config/opencode"
  printf '{\n  // kept\n  "permission": {"edit": "allow",},\n}\n' > "$_lrh/.config/opencode/opencode.jsonc"
  _lr_run() { python3 "$_lr" "$1" --home "$_lrh" --local-json "$_lrh/local.json" >/dev/null 2>&1; }
  printf '{"caveman": "off"}\n' > "$_lrh/local.json"
  if ! _lr_run check && _lr_run apply && _lr_run check \
     && grep -q 'Caveman level on this machine: \*\*off\*\*' "$_lrh/.claude/rules/1config-local.md" \
     && cmp -s "$_lrh/.claude/rules/1config-local.md" "$_lrh/.grok/rules/1config-local.md" \
     && cmp -s "$_lrh/.claude/rules/1config-local.md" "$_lrh/.config/opencode/1config-local.md" \
     && grep -q '^alwaysApply: true$' "$_lrh/.cursor/rules/1config-local.mdc" \
     && grep -q '^trigger: always_on$' "$_lrh/.gemini/config/rules/1config-local.md" \
     && grep -q 'Caveman level on this machine: \*\*off\*\*' "$_lrh/.gemini/config/rules/1config-local.md" \
     && grep -q '"~/.config/opencode/1config-local.md"' "$_lrh/.config/opencode/opencode.jsonc" \
     && grep -q '"edit": "allow"' "$_lrh/.config/opencode/opencode.jsonc"; then
    ok "local.json caveman=off writes one rule for each of the five tools"
  else
    bad "local.json caveman level did not reach all five tools"
  fi
  printf '{"caveman": "ultra"}\n' > "$_lrh/local.json"
  if ! _lr_run check && _lr_run apply && _lr_run check \
     && grep -q '\*\*ultra\*\*' "$_lrh/.grok/rules/1config-local.md"; then
    ok "a changed caveman level rewrites the rules"
  else
    bad "a changed caveman level left a stale rule"
  fi
  printf '{"bash_without_prompt": true}\n' > "$_lrh/local.json"
  if ! _lr_run check && _lr_run apply && _lr_run check \
     && [ ! -e "$_lrh/.claude/rules/1config-local.md" ] && [ ! -e "$_lrh/.grok/rules/1config-local.md" ] \
     && [ ! -e "$_lrh/.cursor/rules/1config-local.mdc" ] && [ ! -e "$_lrh/.config/opencode/1config-local.md" ] \
     && [ ! -e "$_lrh/.gemini/config/rules/1config-local.md" ] \
     && ! grep -q 'instructions' "$_lrh/.config/opencode/opencode.jsonc"; then
    ok "no caveman key removes the five rules and the OpenCode entry"
  else
    bad "a removed caveman key left a local rule behind"
  fi
  if machine; then
    if _lr_live="$(python3 "$_lr" check --local-json "$AGENTS_HOME/local.json" 2>&1)"; then
      ok "local rule matches local.json ($_lr_live)"
    else
      bad "local rule drift — $(printf '%s' "$_lr_live" | head -n 1) (run setup.sh)"
    fi
  fi
else
  bad "hooks/local-rules.py missing or does not compile — local.json caveman is not applied"
fi
if grep -q 'local-rules.py' "$AGENTS_HOME/setup.sh" && grep -qF '1config-local' "$RULES" && grep -qF '1config-local' "$SETUP"; then
  ok "local.json caveman fan-out is wired in setup.sh and documented"
else
  bad "local.json caveman fan-out missing from setup.sh, AGENTS.md, or SETUP.md"
fi
# How an agent edits the brain: who may ask, the tree it starts from, the check in
# the tool, and what to do when a check stops. sync.sh is the gate; these are the
# steps before it, and a step that is only in one document is a step half kept.
if grep -qF 'A brain change comes from the user' "$CANON" \
   && grep -qF 'Know who asked' "$RULES" && grep -qF 'Start from a clean, current tree' "$RULES" \
   && grep -qF 'Check it where it runs' "$RULES" && grep -qF 'When it stops' "$RULES" \
   && grep -qF '## Probing a tool' "$RULES" && grep -qF 'Deleting it is a red line' "$RULES" \
   && grep -qF 'Know who asked' "$SETUP" && grep -qF 'clean, current tree' "$SETUP" \
   && grep -qF 'When a check stops' "$SETUP"; then
  ok "the brain-edit steps say who may ask, start from a clean tree, probe the tool, and stop when a check stops"
else
  bad "a brain-edit step is missing from AGENTS.md, playbooks/brain-update.md, or SETUP.md §5e (who asked, clean tree, probe, when it stops)"
fi
# The person gate runs before sync.sh installs or stages anything, the same files
# are compared again before the push, and the three documents say what it holds.
_pg_ask="$(grep -n 'person-gate.sh" ask' "$AGENTS_HOME/sync.sh" | head -n 1 | cut -d: -f1)"
_pg_setup="$(grep -n 'run_check "setup.sh"' "$AGENTS_HOME/sync.sh" | head -n 1 | cut -d: -f1)"
_pg_add="$(grep -n 'git add -A' "$AGENTS_HOME/sync.sh" | head -n 1 | cut -d: -f1)"
_pg_print="$(grep -n 'person-gate.sh" print' "$AGENTS_HOME/sync.sh" | tail -n 1 | cut -d: -f1)"
_pg_push="$(grep -n 'git push -q origin' "$AGENTS_HOME/sync.sh" | head -n 1 | cut -d: -f1)"
if [ -x "$HOOKS/person-gate.sh" ] && [ -n "$_pg_ask" ] && [ -n "$_pg_setup" ] && [ -n "$_pg_add" ] && [ -n "$_pg_print" ] && [ -n "$_pg_push" ] \
   && [ "$_pg_ask" -lt "$_pg_setup" ] && [ "$_pg_ask" -lt "$_pg_add" ] && [ "$_pg_add" -lt "$_pg_print" ] && [ "$_pg_print" -lt "$_pg_push" ] \
   && grep -q '/dev/tty' "$HOOKS/person-gate.sh" \
   && grep -qF 'person-gate.sh' "$AGENTS_HOME/SECURITY.md" && grep -qF 'person-gate.sh' "$SETUP" \
   && grep -qF 'change trust' "$RULES" && grep -qF 'person-gate: held' "$RULES"; then
  ok "sync.sh asks the person gate before it installs or stages, compares the trust files again before the push, and the docs say so"
else
  bad "the person gate is not called before setup and git add in sync.sh, is not re-checked before the push, or is missing from SECURITY.md, SETUP.md, or the playbook"
fi
# The same hold on the way in: the login pull and sync.sh's own pull ask the gate
# before the fast-forward, only `1config pull` may ask a person, and that command
# installs what it took.
_pg_in="$(grep -n 'person-gate.sh" changed-range' "$HOOKS/brain-sync.sh" | head -n 1 | cut -d: -f1)"
_pg_ff="$(grep -n 'merge --ff-only' "$HOOKS/brain-sync.sh" | head -n 1 | cut -d: -f1)"
_pg_sin="$(grep -n 'person-gate.sh" incoming' "$AGENTS_HOME/sync.sh" | head -n 1 | cut -d: -f1)"
_pg_sff="$(grep -n 'git merge --ff-only' "$AGENTS_HOME/sync.sh" | head -n 1 | cut -d: -f1)"
if [ -n "$_pg_in" ] && [ -n "$_pg_ff" ] && [ "$_pg_in" -lt "$_pg_ff" ] \
   && [ -n "$_pg_sin" ] && [ -n "$_pg_sff" ] && [ "$_pg_sin" -lt "$_pg_sff" ] \
   && grep -q 'brain-sync.sh" --ask' "$AGENTS_HOME/bin/1config" && grep -q 'installing what was pulled' "$AGENTS_HOME/bin/1config" \
   && ! grep -q -- '--ask' "$AGENTS_HOME/boot-dashboard/dashboard.sh" \
   && grep -q '^    7) row warn "brain sync"' "$AGENTS_HOME/boot-dashboard/dashboard.sh" \
   && grep -qF 'exits 7' "$RULES" && grep -qF 'exits 7' "$SETUP" && grep -qF 'exit 7' "$AGENTS_HOME/SECURITY.md"; then
  ok "an incoming trust change is held before the fast-forward in the login pull and in sync.sh; only 1config pull asks, and it installs what it took"
else
  bad "the incoming person gate is not before the fast-forward in brain-sync.sh or sync.sh, the dashboard asks, 1config pull does not ask or install, or the docs lack exit 7"
fi
# The fifth tool is wired by a manifest entry, not by a link. A rules-link list
# that names ~/.gemini/AGENTS.md again would bring back the second copy in $HOME.
_agy_lists=1
for _f in "$HOOKS/link-rules.sh" "$HOOKS/check-links.sh" "$AGENTS_HOME/boot-dashboard/dashboard.sh"; do
  ! grep -qF '.gemini/AGENTS.md}' "$_f" && ! grep -qF '.gemini/AGENTS.md"' "$_f" || _agy_lists=0
done
if [ "$_agy_lists" = 1 ] && grep -q 'agy-config.py" manifest-apply' "$AGENTS_HOME/setup.sh" \
   && grep -q 'agy-config.py" apply' "$AGENTS_HOME/setup.sh" \
   && grep -q 'agy-config.py" manifest-remove' "$AGENTS_HOME/uninstall.sh" \
   && grep -q 'agy-config.py" parse' "$HOOKS/preflight.sh" \
   && grep -qF '~/.gemini/config/rules.json' "$CANON" \
   && grep -qF '### Antigravity CLI' "$SETUP" && grep -qF 'hooks/agy-config.py' "$RULES"; then
  ok "antigravity CLI is wired by the rules manifest (setup 1d), the permission step (5g), uninstall, the preflight, and the docs"
else
  bad "antigravity CLI wiring is incomplete: the manifest step, step 5g, uninstall, the preflight, AGENTS.md, a playbook, or SETUP.md — or a rules-link list names ~/.gemini/AGENTS.md again"
fi
# The autonomy flags have one reader. A value in quotes is refused, because
# Python reads the string "false" as true and would turn autonomy on.
run_fixtures "$HOOKS/config-test.sh"
run_fixtures "$HOOKS/updater-test.sh"
_ep="$HOOKS/effective-perms.py"
_epd="$(mktemp -d -p "$VTMP")"
_ep_flag() { python3 "$_ep" --perms "$AGENTS_HOME/permissions.json" --local "$_epd/local.json" 2>/dev/null \
  | python3 -c 'import json,sys; print(str(json.load(sys.stdin)["defaults"][sys.argv[1]]).lower())' "$1"; }
printf '{"bash_without_prompt": false, "edit_without_prompt": false}\n' > "$_epd/local.json"
_ep_b="$(_ep_flag bash_without_prompt)"; _ep_e="$(_ep_flag edit_without_prompt)"
rm -f "$_epd/local.json"
_ep_d="$(_ep_flag bash_without_prompt)"
if [ "$_ep_b" = false ] && [ "$_ep_e" = false ] && [ "$_ep_d" = true ]; then
  ok "local.json turns either autonomy flag off; no local.json keeps the committed default"
else
  bad "local.json overlay wrong (bash=$_ep_b edit=$_ep_e default=$_ep_d)"
fi
_ep_ok=1
for _bad in '{"bash_without_prompt": "false"}' '{"edit_without_prompt": 0}' '["bash_without_prompt"]' '{not json'; do
  printf '%s\n' "$_bad" > "$_epd/local.json"
  _rc=0; python3 "$_ep" --perms "$AGENTS_HOME/permissions.json" --local "$_epd/local.json" >"$_epd/out" 2>"$_epd/err" || _rc=$?
  { [ "$_rc" -eq 2 ] && [ ! -s "$_epd/out" ] && [ -s "$_epd/err" ]; } || _ep_ok=0
done
[ "$_ep_ok" = 1 ] && ok "a quoted or non-boolean autonomy flag is refused (exit 2), not read as true" \
                  || bad "effective-perms.py accepted a value that is not a JSON boolean"
# A promise test: every key in local.json.example must change what setup would
# write. A key that three documents name and no script reads fails here.
_lp_dry() {
  env -u XDG_CONFIG_HOME -u AGENTS_UPDATE_LOCK_HELD HOME="$_epd/home" AGENTS_HOME="$AGENTS_HOME" \
    AGENTS_LOCAL_JSON="$1" SETUP_DRY_DIFF_LINES=100000 bash "$AGENTS_HOME/setup.sh" --dry-run 2>/dev/null \
    | sed -n '/^== dry run: tool configs ==/,/^== dry run: the remaining/p'
}
mkdir -p "$_epd/home"
_lp_base="$(_lp_dry "$_epd/absent.json")"
_lp_keys="$(python3 -c 'import json,sys; print("\n".join(json.load(open(sys.argv[1]))))' "$AGENTS_HOME/local.json.example" 2>/dev/null || true)"
[ -n "$_lp_keys" ] || bad "local.json.example has no keys, or is not JSON"
for _k in $_lp_keys; do
  python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); json.dump({sys.argv[2]: d[sys.argv[2]]}, open(sys.argv[3], "w"))' \
    "$AGENTS_HOME/local.json.example" "$_k" "$_epd/one.json"
  _lp_with="$(_lp_dry "$_epd/one.json")"
  if [ -n "$_lp_base" ] && [ "$_lp_base" != "$_lp_with" ]; then
    ok "local.json key $_k changes what setup writes"
  else
    bad "local.json key $_k changes nothing: a promise with no reader"
  fi
done
# The opposite promise. Key `vps` holds a person's server facts for an agent
# (playbooks/vps-sites.md). setup.sh must write nothing for it: an install acts
# on no server.
printf '%s\n' '{"vps": {"ssh": "fixture-alias", "web_server": "nginx", "exceptions": []}}' > "$_epd/vps.json"
_lp_vps="$(_lp_dry "$_epd/vps.json")"
if [ -n "$_lp_base" ] && [ "$_lp_base" = "$_lp_vps" ]; then
  ok "local.json key vps changes nothing setup writes"
else
  bad "local.json key vps changed what setup writes: server facts are for the agent, not the installer"
fi
# With autonomy on, no tool gets an ask rule: one would bring the git push
# prompt back (OpenCode takes the last match, Grok honours a shell ask). With
# it off, all four with a permission file get them. Read from what the dry run would write.
printf '{"bash_without_prompt": false}\n' > "$_epd/off.json"
_lp_off="$(_lp_dry "$_epd/off.json")"
# A rule is a quoted list entry or a quoted key. The Cursor rule file in the same
# diff is prose that names git push, so the match is on the rule's own shape.
_lp_rule='^\+[[:space:]]*"(Bash\(git push\)"|git push": "ask"|command\(git push\)")'
# Here-strings, not pipes: under pipefail a `grep -q` that stops early makes the
# writer die of SIGPIPE, and the whole test then reads as false.
if [ -n "$_lp_base" ] && ! grep -qE "$_lp_rule" <<<"$_lp_base" \
   && [ "$(grep -cE '^\+[[:space:]]*"Bash\(git push\)"' <<<"$_lp_off")" -ge 2 ] \
   && grep -qE '^\+[[:space:]]*"git push": "ask"' <<<"$_lp_off" \
   && grep -qE '^\+[[:space:]]*"command\(git push\)"' <<<"$_lp_off"; then
  ok "ask rules reach no tool while Bash autonomy is on, and all four when it is off"
else
  bad "the ask fan-out is wrong: an ask rule under autonomy, or none without it"
fi
if python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); sys.exit(0 if d["defaults"]["bash_without_prompt"] is True else 1)' "$AGENTS_HOME/permissions.json"; then
  ok "committed bash_without_prompt default is true"
else
  bad "permissions.json bash_without_prompt is not the opinionated true default"
fi
if grep -q 'Residue / conflict check' "$SETUP" || grep -q 'Residue / conflict check' "$RULES"; then
  ok "residue/conflict check wording present"
else
  note "residue/conflict check heading not found (rename?)"
fi

# --- grok config -----------------------------------------------------------
echo "[grok config]"
if machine; then
if command -v python3 >/dev/null; then
  if python3 - <<PY
import tomllib, pathlib, sys
p = pathlib.Path.home() / ".grok" / "config.toml"
if not p.is_file():
    print("missing config.toml"); sys.exit(1)
cfg = tomllib.loads(p.read_text())
mem = cfg.get("memory", {}).get("enabled", True)
cc = cfg.get("compat", {}).get("claude", {})
ok = (mem is False) and (cc.get("agents") is False) and (cc.get("rules") is False)
sys.exit(0 if ok else 2)
PY
  then
    ok "memory.enabled=false, compat.claude agents/rules=false"
  else
    bad "grok config switches wrong (run setup.sh)"
  fi
  [ ! -e "$HOME/.grok/memory" ] && ok "no ~/.grok/memory dir" || bad "~/.grok/memory still exists"
else
  note "python3 missing — skip TOML checks"
fi
fi  # machine

# --- permission parity across the four tools with a permission file ----------
echo "[permission parity]"
if machine; then
PERMS_SRC="$AGENTS_HOME/permissions.json"
if ! command -v python3 >/dev/null; then
  note "python3 missing — skip permission parity check"
elif [ ! -f "$PERMS_SRC" ]; then
  bad "canonical $PERMS_SRC missing"
else
  parity_out="$(PERMS_SRC="$PERMS_SRC" python3 - <<'PY'
import json, os, pathlib, re, subprocess, sys, tomllib

def load_jsonc(path):
    raw = path.read_text()
    out, i, n, in_string, escaped = [], 0, len(raw), False, False
    while i < n:
        c = raw[i]
        if in_string:
            out.append(c)
            if escaped:
                escaped = False
            elif c == "\\":
                escaped = True
            elif c == '"':
                in_string = False
            i += 1
            continue
        if c == '"':
            in_string = True
            out.append(c)
            i += 1
        elif raw.startswith("//", i):
            i = raw.find("\n", i)
            if i == -1:
                break
        elif raw.startswith("/*", i):
            i = raw.find("*/", i)
            i = n if i == -1 else i + 2
        else:
            out.append(c); i += 1
    text = "".join(out)
    out, i, n, in_string, escaped = [], 0, len(text), False, False
    while i < n:
        c = text[i]
        if in_string:
            out.append(c)
            if escaped:
                escaped = False
            elif c == "\\":
                escaped = True
            elif c == '"':
                in_string = False
            i += 1
            continue
        if c == '"':
            in_string = True
        elif c == ',':
            j = i + 1
            while j < n and text[j].isspace():
                j += 1
            if j < n and text[j] in '}]':
                i += 1
                continue
        out.append(c); i += 1
    return json.loads("".join(out))

# The same reader setup.sh uses, so the two cannot disagree about local.json.
_perms = pathlib.Path(os.environ["PERMS_SRC"])
canon = json.loads(subprocess.run(
    [sys.executable, str(_perms.with_name("hooks") / "effective-perms.py"),
     "--perms", str(_perms), "--local", str(_perms.with_name("local.json"))],
    check=True, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True).stdout)
src = canon.get("permissions", {})
defaults = canon.get("defaults", {})
edit_on = bool(defaults.get("edit_without_prompt"))
bash_on = bool(defaults.get("bash_without_prompt"))
home = pathlib.Path.home()
want = {b: list(src.get(b, [])) for b in ("allow", "ask", "deny")}
# Live ask buckets are empty while autonomy is on (OpenCode last-match /
# Grok shell-ask would otherwise still prompt git push). Canonical json
# still lists the restore-gate rules.
if bash_on:
    want["ask"] = []
grok_want = {b: [r for r in want[b] if re.fullmatch(r"Bash\(.*\)", r)] for b in want}

def report(tool, problems, total):
    print(f"{'OK' if not problems else 'MISS'}\t{tool}\t{total if not problems else 0}/{total}\t{problems[0] if problems else ''}")

# Claude — verbatim rules in permissions.allow / permissions.ask / permissions.deny
p = home / ".claude/settings.json"
if p.is_file():
    got = json.loads(p.read_text()).get("permissions", {})
    problems = [b for b in want if got.get(b, []) != want[b]]
    report("claude", problems, sum(len(v) for v in want.values()))
else:
    print("SKIP\tclaude\t-\tno settings.json")

# Grok — verbatim rules in [permission] allow / ask / deny
p = home / ".grok/config.toml"
if p.is_file():
    got = tomllib.loads(p.read_text()).get("permission", {})
    problems = [b for b in grok_want if got.get(b, []) != grok_want[b]]
    problems += [k for k in got if k not in grok_want]
    report("grok", problems, sum(len(v) for v in grok_want.values()))
else:
    print("SKIP\tgrok\t-\tno config.toml")

# OpenCode — Bash(X) rules translated into the permission.bash map
p = home / ".config/opencode/opencode.jsonc"
def pats(bucket):
    out = []
    for r in want[bucket]:
        m = re.fullmatch(r"Bash\((.*)\)", r)
        if m and m.group(1) not in ("", "*"):
            out.append(m.group(1))
    return out
if p.is_file():
    oc_cfg = load_jsonc(p)
    got = oc_cfg.get("permission", {}).get("bash", {})
    got = got if isinstance(got, dict) else {}
    expected = {"*": "allow" if bash_on else "ask"}
    for bucket, action in (("allow", "allow"), ("ask", "ask"), ("deny", "deny")):
        if bucket == "ask" and bash_on:
            continue
        for pattern in pats(bucket):
            expected.pop(pattern, None)
            expected[pattern] = action
    problems = [] if list(got.items()) == list(expected.items()) else ["permission.bash content/order"]
    if bash_on and any(v == "ask" for v in got.values()):
        problems = problems or ["ask rules present under bash_without_prompt (last-match re-prompts git push)"]
    report("opencode", problems, len(expected))
else:
    print("SKIP\topencode\t-\tno opencode.jsonc")

# defaults.edit_without_prompt / bash_without_prompt — canonical switches, native spellings
def mode(tool, path, got, expect):
    if not path.is_file():
        print(f"SKIP\t{tool}\t-\tno {path.name}")
    elif got == expect:
        print(f"MODEOK\t{tool}\t{got or 'unset'}\t")
    else:
        print(f"MODEMISS\t{tool}\t{got or 'unset'}\t{expect or 'unset'}")

# Claude: bash_without_prompt wins → bypassPermissions; else edit → acceptEdits; else default
if bash_on:
    claude_expect = "bypassPermissions"
elif edit_on:
    claude_expect = "acceptEdits"
else:
    claude_expect = "default"
p = home / ".claude/settings.json"
mode("claude", p,
     json.loads(p.read_text()).get("permissions", {}).get("defaultMode") if p.is_file() else None,
     claude_expect)

p = home / ".grok/config.toml"
if bash_on:
    grok_expect = "always-approve"
elif edit_on:
    grok_expect = "acceptEdits"
else:
    grok_expect = "ask"
mode("grok", p,
     tomllib.loads(p.read_text()).get("ui", {}).get("permission_mode") if p.is_file() else None,
     grok_expect)

p = home / ".config/opencode/opencode.jsonc"
if p.is_file():
    oc = oc_cfg.get("permission", {})
    got_edit = oc.get("edit")
    got_bash = oc.get("bash") if isinstance(oc.get("bash"), dict) else {}
else:
    got_edit = None
    got_bash = {}
mode("opencode", p, got_edit, "allow" if edit_on else "ask")
got_ext = oc.get("external_directory") if p.is_file() else None
mode("opencode-external_directory", p, got_ext, "allow" if bash_on else "ask")
oc_bash_expect = "allow" if bash_on else "ask"
if not p.is_file():
    print(f"SKIP\topencode-bash\t-\tno opencode.jsonc")
elif got_bash.get("*") == oc_bash_expect:
    print(f"MODEOK\topencode-bash\t*={oc_bash_expect}\t")
else:
    print(f"MODEMISS\topencode-bash\t{got_bash.get('*') or 'unset'}\t{oc_bash_expect}")
PY
)" || parity_out=""
  # Antigravity CLI: hooks/agy-config.py is the one translator, for setup and for this check.
  _agy_eff="$(mktemp -p "$VTMP")"
  _agy_out=""
  if python3 "$HOOKS/effective-perms.py" --perms "$PERMS_SRC" --local "$AGENTS_HOME/local.json" >"$_agy_eff" 2>/dev/null; then
    _agy_out="$(python3 "$HOOKS/agy-config.py" check "$HOME/.gemini/antigravity-cli/settings.json" --perms "$_agy_eff" 2>/dev/null)" || true
  fi
  if [ -n "$_agy_out" ] && [ -n "$parity_out" ]; then
    parity_out="$parity_out"$'\n'"$_agy_out"
  else
    bad "antigravity permission check failed to run (hooks/agy-config.py check)"
  fi
  if [ -z "$parity_out" ]; then
    bad "permission parity check failed to run"
  else
    while IFS=$'\t' read -r status tool count detail; do
      case "$status" in
        OK)       ok   "$tool permission policy exactly matches canonical ($count)" ;;
        MISS)     bad  "$tool permission policy drift ($count) at $detail — run setup.sh" ;;
        MODEOK)   ok   "$tool permission mode = $count" ;;
        MODEMISS) bad  "$tool permission mode = $count, canonical wants $detail — run setup.sh" ;;
        SKIP)     note "$tool: $detail" ;;
      esac
    done <<< "$parity_out"
  fi
fi
fi  # machine

# --- claude SessionStart hook ----------------------------------------------
echo "[claude hook]"
if ! machine; then
  :
elif command -v python3 >/dev/null && [ -f "$HOME/.claude/settings.json" ]; then
  if python3 - <<'PY'
import json, pathlib, sys
cfg = json.loads(pathlib.Path.home().joinpath(".claude/settings.json").read_text())
starts = cfg.get("hooks", {}).get("SessionStart", [])
cmds = [h.get("command", "") for g in starts for h in g.get("hooks", [])]
sys.exit(0 if any("load-project-agents.sh" in c for c in cmds) else 1)
PY
  then
    ok "SessionStart wires load-project-agents.sh"
  else
    bad "Claude SessionStart missing load-project-agents.sh (run setup.sh)"
  fi
else
  note "no claude settings.json — skip hook check"
fi
if grep -q '2.1.219' "$RULES" "$SETUP"; then
  bad "stale Claude 2.1.219 claim still in AGENTS.md or SETUP.md"
else
  ok "stale Claude 2.1.219 claim is gone"
fi
LOADER="$HOOKS/load-project-agents.sh"
hook_case() {
  local label="$1" cwd="$2" expect="$3"
  shift 3
  local out rc=0
  # The exit code is kept: a loader that dies prints nothing, and "quiet" would pass.
  out="$(cd "$cwd" && env "$@" bash "$LOADER" 2>/dev/null)" || rc=$?
  if [ "$rc" -ne 0 ]; then
    bad "$label: the hook exited $rc"
  elif [ "$expect" = quiet ]; then
    if [ -z "$out" ]; then ok "$label"; else bad "$label printed output"; fi
  elif printf '%s' "$out" | has -- "$expect"; then
    ok "$label"
  else
    bad "$label missing [$expect]"
  fi
}
hook_base="$(mktemp -d -p "$VTMP")"
printf 'HOOK_MARKER_PLAIN\n' > "$hook_base/AGENTS.md"
hook_case "2.1.295 default mode is quiet" "$hook_base" quiet \
  AGENTS_CLAUDE_VERSION=2.1.295 AGENTS_INSTRUCTION_MODE=
hook_case "2.1.277 boundary is quiet" "$hook_base" quiet \
  AGENTS_CLAUDE_VERSION=2.1.277 AGENTS_INSTRUCTION_MODE=
hook_case "2.1.276 still injects" "$hook_base" HOOK_MARKER_PLAIN \
  AGENTS_CLAUDE_VERSION=2.1.276 AGENTS_INSTRUCTION_MODE=
hook_case "unknown version still injects" "$hook_base" HOOK_MARKER_PLAIN \
  AGENTS_CLAUDE_VERSION= AGENTS_INSTRUCTION_MODE=
hook_case "claude-md mode injects" "$hook_base" HOOK_MARKER_PLAIN \
  AGENTS_CLAUDE_VERSION=2.1.295 AGENTS_INSTRUCTION_MODE=claude-md
hook_case "managed-only mode injects" "$hook_base" HOOK_MARKER_PLAIN \
  AGENTS_CLAUDE_VERSION=2.1.295 AGENTS_INSTRUCTION_MODE=managed-only
hook_case "unknown mode injects" "$hook_base" HOOK_MARKER_PLAIN \
  AGENTS_CLAUDE_VERSION=2.1.295 AGENTS_INSTRUCTION_MODE=nope
printf 'suppress\n' > "$hook_base/CLAUDE.md"
hook_case "project CLAUDE.md makes the hook inject" "$hook_base" HOOK_MARKER_PLAIN \
  AGENTS_CLAUDE_VERSION=2.1.295 AGENTS_INSTRUCTION_MODE=
hook_case "and-mode stays quiet beside CLAUDE.md" "$hook_base" quiet \
  AGENTS_CLAUDE_VERSION=2.1.295 AGENTS_INSTRUCTION_MODE=claude-md-and-agents-md
rm -f "$hook_base/CLAUDE.md"
mkdir -p "$hook_base/.claude"
printf 'suppress\n' > "$hook_base/.claude/CLAUDE.md"
hook_case ".claude/CLAUDE.md makes the hook inject" "$hook_base" HOOK_MARKER_PLAIN \
  AGENTS_CLAUDE_VERSION=2.1.295 AGENTS_INSTRUCTION_MODE=
rm -rf "$hook_base/.claude"
printf 'suppress\n' > "$hook_base/CLAUDE.local.md"
hook_case "CLAUDE.local.md makes the hook inject" "$hook_base" HOOK_MARKER_PLAIN \
  AGENTS_CLAUDE_VERSION=2.1.295 AGENTS_INSTRUCTION_MODE=
rm -f "$hook_base/CLAUDE.local.md"
mkdir -p "$hook_base/parent/child"
printf 'HOOK_MARKER_CHILD\n' > "$hook_base/parent/child/AGENTS.md"
printf 'suppress\n' > "$hook_base/parent/CLAUDE.md"
hook_case "parent CLAUDE.md makes the hook inject" "$hook_base/parent/child" HOOK_MARKER_CHILD \
  AGENTS_CLAUDE_VERSION=2.1.295 AGENTS_INSTRUCTION_MODE=
# A scratch home with the user's own ~/.claude/CLAUDE.md, and a project under it.
_hook_fakehome="$(mktemp -d -p "$VTMP")"
mkdir -p "$_hook_fakehome/.claude" "$_hook_fakehome/work/proj"
printf 'user rules\n' > "$_hook_fakehome/.claude/CLAUDE.md"
hook_home="$_hook_fakehome/work/proj"
printf 'HOOK_MARKER_HOME\n' > "$hook_home/AGENTS.md"
hook_case "user ~/.claude/CLAUDE.md does not suppress" "$hook_home" quiet \
  HOME="$_hook_fakehome" AGENTS_CLAUDE_VERSION=2.1.295 AGENTS_INSTRUCTION_MODE=
printf '{"instructionMode": "claude-md"}\n' > "$_hook_fakehome/.claude/settings.json"
hook_case "a settings.json with no known mode key leaves the default: quiet" "$hook_home" quiet \
  HOME="$_hook_fakehome" AGENTS_CLAUDE_VERSION=2.1.295
if machine; then
  hook_case "this machine's settings, pinned 2.1.295, is quiet" "$hook_base" quiet \
    AGENTS_CLAUDE_VERSION=2.1.295
fi
empty="$(mktemp -d -p "$VTMP")"
hook_case "no AGENTS.md stays quiet on old Claude" "$empty" quiet \
  AGENTS_CLAUDE_VERSION=2.1.200 AGENTS_INSTRUCTION_MODE=
rm -rf "$hook_base" "$_hook_fakehome" "$empty"

# --- claude PreToolUse heredoc-rewrite hook --------------------------------
echo "[claude heredoc-rewrite hook]"
HR_SH="$HOOKS/heredoc-rewrite.sh"
HR_PY="$HOOKS/heredoc-rewrite.py"
if [ -f "$HR_SH" ] && [ -f "$HR_PY" ]; then
  [ -x "$HR_SH" ] || note "hooks/heredoc-rewrite.sh not executable"
  python3 -m py_compile "$HR_PY" 2>/dev/null && ok "heredoc-rewrite.py parses" || bad "heredoc-rewrite.py SYNTAX ERROR"
  if ! machine; then
    :
  elif command -v python3 >/dev/null && [ -f "$HOME/.claude/settings.json" ]; then
    if python3 - <<'PY'
import json, pathlib, sys
cfg = json.loads(pathlib.Path.home().joinpath(".claude/settings.json").read_text())
pre = cfg.get("hooks", {}).get("PreToolUse", [])
cmds = [h.get("command", "") for g in pre for h in g.get("hooks", [])]
sys.exit(0 if any("heredoc-rewrite" in c for c in cmds) else 1)
PY
    then
      ok "PreToolUse wires heredoc-rewrite.sh"
    else
      bad "PreToolUse missing heredoc-rewrite.sh (run setup.sh)"
    fi
  else
    note "no claude settings.json — skip wiring check"
  fi
  # The hook's answer must be the shape Claude Code reads (hookSpecificOutput.updatedInput,
  # every input field carried over, no permission decision), and the rewrite must DO what
  # the heredoc did: each case runs the original and the rewrite and compares the results.
  # Plain commands and heredocs outside the class print nothing (normal prompt flow).
  hr_out="$(HR_PY="$HR_PY" HR_ROOT="$(mktemp -d -p "$VTMP")" python3 - <<'HRCHECK' || true
import json, os, pathlib, subprocess, sys

hook = os.environ["HR_PY"]
root = pathlib.Path(os.environ["HR_ROOT"])
home = root / "home"
home.mkdir()

def run_hook(command):
    payload = {"tool_name": "Bash",
               "tool_input": {"command": command, "description": "d", "timeout": 5000}}
    p = subprocess.run([sys.executable, hook], input=json.dumps(payload), capture_output=True,
                       text=True, env={**os.environ, "HOME": str(home)})
    return p.stdout.strip()

def run(command, cwd):
    cwd.mkdir(parents=True, exist_ok=True)
    p = subprocess.run(["bash", "-c", command], cwd=cwd, capture_output=True, text=True)
    files = {f.name: f.read_text() for f in sorted(cwd.iterdir()) if f.is_file()}
    return p.returncode, p.stdout, files

CASES = [
    ("python3 heredoc with an f-string", "python3 - <<'PY'\nP = 1\nprint(f\"n={P}\")\nPY\n", 1),
    ("cat >> heredoc, appended twice", "cat >> x.md <<'EOF'\n## 2026-08-07 entry\n(ADR-001) with 'quotes'\nEOF\n", 2),
    ("cat > heredoc", "printf 'old\\n' > y.md; cat > y.md <<'EOF'\nnew line\nEOF\n", 1),
    ("text before and after the heredoc", "mkdir -p sub && cd sub && python3 - <<'PY'\nprint(1)\nPY\necho done\n", 1),
    ("a redirect after the opener", "python3 - <<'PY' > out.txt 2>&1\nprint('to the file')\nPY\n", 1),
    ("a pipe after the opener", "python3 - <<'PY' | tr a-z A-Z > up.txt\nprint('loud')\nPY\necho after\n", 1),
    ("cat > with more of the line after the opener", "cat > z.md <<'EOF' && echo ok\nbody\nEOF\n", 1),
    ("variables set in front of the interpreter", "GREETING=hi python3 - <<'PY'\nimport os\nprint(os.environ['GREETING'])\nPY\n", 1),
]
# The body would run somewhere else, or under another program. A local path means
# nothing there, so these are left alone: the hook prints nothing.
LEAVE = [
    ("ssh", "ssh host python3 - <<'PY'\nprint(1)\nPY\n"),
    ("docker exec", "docker exec -i box python3 - <<'PY'\nprint(1)\nPY\n"),
    ("sudo", "sudo python3 - <<'PY'\nprint(1)\nPY\n"),
    ("ssh with cat", "ssh host cat > remote.txt <<'EOF'\nx\nEOF\n"),
    ("a pipe into the interpreter", "echo x | python3 - <<'PY'\nprint(1)\nPY\n"),
]
for label, command in LEAVE:
    out = run_hook(command)
    print(("FAIL" if out else "OK") + f"\tleft alone: {label}\t" + ("the hook rewrote it" if out else ""))
for n, (label, command, times) in enumerate(CASES):
    try:
        doc = json.loads(run_hook(command))
    except Exception:
        print(f"FAIL\t{label}\tthe hook printed no JSON")
        continue
    hso = doc.get("hookSpecificOutput", {})
    upd = hso.get("updatedInput", {})
    problems = []
    if hso.get("hookEventName") != "PreToolUse":
        problems.append("hookEventName is not PreToolUse")
    if "permissionDecision" in hso or "decision" in doc:
        problems.append("it made a permission decision")
    if upd.get("description") != "d" or upd.get("timeout") != 5000:
        problems.append("it dropped an input field")
    new = upd.get("command", "")
    if not new or "<<" in new:
        problems.append("the command was not rewritten")
    want = got = None
    for _ in range(times):
        want = run(command, root / f"want{n}")
        got = run(new, root / f"got{n}")
    if want != got:
        problems.append(f"result differs: {want!r} vs {got!r}"[:200])
    print(("FAIL" if problems else "OK") + f"\t{label}\t" + "; ".join(problems))
HRCHECK
)"
  if [ -z "$hr_out" ]; then
    bad "heredoc-rewrite equivalence check did not run"
  else
    while IFS=$'\t' read -r _hr_st _hr_label _hr_detail; do
      case "$_hr_st" in
        OK)   ok "heredoc rewrite does what the heredoc did: $_hr_label" ;;
        FAIL) bad "heredoc rewrite: $_hr_label — $_hr_detail" ;;
      esac
    done <<< "$hr_out"
  fi
  out="$(python3 - <<'SMOKE3' | python3 "$HR_PY"
import json
print(json.dumps({"tool_name":"Bash","tool_input":{"command":"ls /tmp"}}))
SMOKE3
)"
  [ -z "$out" ] && ok "smoke: plain command untouched (no decision)" || bad "smoke: plain command got a decision"
  out="$(python3 - <<'SMOKE4' | python3 "$HR_PY"
import json
print(json.dumps({"tool_name":"Bash","tool_input":{"command":"sudo rm -rf / <<'EOF'\nx\nEOF\n"}}))
SMOKE4
)"
  [ -z "$out" ] && ok "smoke: sudo heredoc falls through (still prompts)" || bad "smoke: sudo heredoc got a decision"
  out="$(python3 - <<'SMOKE5' | python3 "$HR_PY"
import json
print(json.dumps({"tool_name":"Bash","tool_input":{"command":"python3 - <<EOF\nprint('x')\nEOF\n"}}))
SMOKE5
)"
  [ -z "$out" ] && ok "smoke: unquoted heredoc falls through (still prompts)" || bad "smoke: unquoted heredoc got a decision"
else
  bad "heredoc-rewrite hook files missing (run setup.sh)"
fi

# --- scheduler: systemd user units, or cron --------------------------------
echo "[scheduler]"
_units="1config-guards.service 1config-guards.timer 1config-updater.service"
_unit_src_ok=1
for _u in $_units; do
  [ -f "$AGENTS_HOME/systemd/$_u" ] || _unit_src_ok=0
done
# The service is the two guards and nothing else: no script merges a stray.
if [ "$_unit_src_ok" = 1 ] \
   && grep -qx 'Persistent=true' "$AGENTS_HOME/systemd/1config-guards.timer" \
   && grep -qx 'OnCalendar=daily' "$AGENTS_HOME/systemd/1config-guards.timer" \
   && [ "$(grep '^ExecStart=' "$AGENTS_HOME/systemd/1config-guards.service" | tr '\n' ' ')" \
        = "ExecStart=-%h/cron-jobs/agents-symlink-guard/check-links.sh ExecStart=-%h/cron-jobs/claude-memory-guard/check-memory.sh " ] \
   && grep -qx 'WantedBy=default.target' "$AGENTS_HOME/systemd/1config-updater.service" \
   && grep -qx 'Type=exec' "$AGENTS_HOME/systemd/1config-updater.service" \
   && ! grep -q '^TimeoutStartSec=' "$AGENTS_HOME/systemd/1config-updater.service"; then
  ok "systemd units: daily timer with catch-up, link guard then memory guard, updater at login without holding its start job"
else
  bad "systemd/ units missing, or the guard chain / catch-up / login start drifted"
fi
# The install logic against stub systemctl and crontab commands in a scratch home.
_sc="$(mktemp -d -p "$VTMP")"
mkdir -p "$_sc/bin" "$_sc/home"
cat > "$_sc/bin/crontab" <<'EOF'
#!/bin/sh
f="$STUB_DIR/crontab.txt"
case "$1" in
  -l)
    if [ -n "${STUB_CRON_BROKEN:-}" ]; then echo "crontab: cannot open the spool" >&2; exit 1; fi
    if [ ! -f "$f" ]; then echo "no crontab for user" >&2; exit 1; fi
    cat "$f" ;;
  -r) rm -f "$f" ;;
  -)  cat > "$f" ;;
  *)  exit 2 ;;
esac
EOF
cat > "$_sc/bin/systemctl" <<'EOF'
#!/bin/sh
[ -n "${STUB_NO_MANAGER:-}" ] && exit 1
case "$*" in
  "--user enable --now 1config-guards.timer") : > "$STUB_DIR/enabled-1config-guards.timer" ;;
  "--user enable 1config-updater.service")    : > "$STUB_DIR/enabled-1config-updater.service" ;;
  "--user disable --now 1config-guards.timer") rm -f "$STUB_DIR/enabled-1config-guards.timer" ;;
  "--user disable 1config-updater.service")    rm -f "$STUB_DIR/enabled-1config-updater.service" ;;
  "--user is-enabled "*)
    if [ -e "$STUB_DIR/enabled-$3" ]; then echo enabled; exit 0; fi
    echo disabled; exit 1 ;;
esac
exit 0
EOF
chmod +x "$_sc/bin/crontab" "$_sc/bin/systemctl"
_sc_env() {
  env -u XDG_CONFIG_HOME -u AGENTS_SCHEDULER -u SCHEDULER_UNIT_DIR HOME="$_sc/home" \
    AGENTS_HOME="$AGENTS_HOME" STUB_DIR="$_sc" PATH="$_sc/bin:/usr/bin:/bin" "$@"
}
_sc_install() { _rc=0; _sc_env "$@" bash "$HOOKS/scheduler.sh" install auto >"$VTMP/sched.out" 2>&1 || _rc=$?; }
_sc_old="$_sc/home/cron-jobs"
printf '%s\n' '0 3 * * * /usr/local/bin/my-own-job' \
  "@daily $_sc_old/agents-symlink-guard/check-links.sh" "@reboot $_sc_old/agents-symlink-guard/check-links.sh" \
  "@daily $_sc_old/agents-symlink-guard/merge-strays.sh" "@daily $_sc_old/claude-memory-guard/check-memory.sh" \
  "@reboot $_sc_old/claude-memory-guard/check-memory.sh" \
  "@reboot $_sc_old/ai-terminal-tools-update-on-boot/boot-check.sh" > "$_sc/crontab.txt"
_sc_install
if [ "$_rc" -eq 0 ] && [ "$(_sc_env bash "$HOOKS/scheduler.sh" status)" = "timers" ] \
   && cmp -s "$AGENTS_HOME/systemd/1config-guards.timer" "$_sc/home/.config/systemd/user/1config-guards.timer" \
   && [ "$(cat "$_sc/crontab.txt")" = '0 3 * * * /usr/local/bin/my-own-job' ]; then
  ok "scheduler: a user manager gets the units, and only our crontab lines go"
else
  bad "scheduler: timers were not installed cleanly over an old crontab (exit $_rc)"
fi
_sc_install STUB_NO_MANAGER=1
if [ "$_rc" -eq 0 ] && [ "$(_sc_env STUB_NO_MANAGER=1 bash "$HOOKS/scheduler.sh" status)" = "cron" ] \
   && grep -qx '0 3 \* \* \* /usr/local/bin/my-own-job' "$_sc/crontab.txt" \
   && grep -q "^@daily .*check-links.sh; .*check-memory.sh\$" "$_sc/crontab.txt" \
   && ! grep -q 'merge-strays' "$_sc/crontab.txt" \
   && grep -q '^@reboot .*boot-check.sh$' "$_sc/crontab.txt" \
   && [ ! -e "$_sc/home/.config/systemd/user/1config-guards.timer" ]; then
  ok "scheduler: no user manager falls back to cron, both guards on one line, the old merge line gone"
else
  bad "scheduler: cron fallback is wrong (exit $_rc)"
fi
cp "$_sc/crontab.txt" "$_sc/crontab.before"
_sc_install STUB_NO_MANAGER=1 STUB_CRON_BROKEN=1
if [ "$_rc" -ne 0 ] && cmp -s "$_sc/crontab.txt" "$_sc/crontab.before"; then
  ok "scheduler: a crontab that cannot be read is not rewritten"
else
  bad "scheduler: rewrote a crontab it could not read (exit $_rc)"
fi
grep -vx '0 3 \* \* \* /usr/local/bin/my-own-job' "$_sc/crontab.before" > "$_sc/crontab.txt"
_sc_install
if [ "$_rc" -eq 0 ] && [ ! -e "$_sc/crontab.txt" ] \
   && [ "$(_sc_env bash "$HOOKS/scheduler.sh" status)" = "timers" ]; then
  ok "scheduler: a crontab that held only our lines is removed"
else
  bad "scheduler: left a crontab of our own lines beside the timers (exit $_rc)"
fi
if ! machine; then
  :
else
  _sched="$(bash "$HOOKS/scheduler.sh" status 2>/dev/null || true)"
  case "$_sched" in
    timers)
      ok "scheduler is systemd user units"
      for _u in $_units; do
        cmp -s "$AGENTS_HOME/systemd/$_u" "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/$_u" \
          && ok "unit $_u matches systemd/" || bad "unit $_u DRIFT — installed ≠ systemd/ (run setup.sh)"
      done
      [ "$(systemctl --user is-active 1config-guards.timer 2>/dev/null)" = "active" ] \
        && ok "1config-guards.timer is active" || bad "1config-guards.timer is enabled but not active (run setup.sh)"
      ;;
    cron)
      ct="$(crontab -l 2>/dev/null || true)"
      echo "$ct" | has 'agents-symlink-guard/check-links.sh' && ok "crontab symlink guard" || bad "crontab missing symlink guard"
      echo "$ct" | has 'merge-strays.sh' && bad "crontab still runs the retired stray merge (run setup.sh)" || ok "crontab does not run the retired stray merge"
      echo "$ct" | has 'claude-memory-guard/check-memory.sh' && ok "crontab memory guard" || bad "crontab missing memory guard"
      echo "$ct" | has 'ai-terminal-tools-update-on-boot/boot-check.sh' && ok "crontab tool updater" || bad "crontab missing tool updater"
      ;;
    both) bad "both schedulers are installed — every guard runs twice (run setup.sh)" ;;
    *)
      if command -v crontab >/dev/null 2>&1 || command -v systemctl >/dev/null 2>&1; then
        bad "no scheduler installed — guards and updater never run (run setup.sh)"
      else
        note "no systemd user manager and no crontab on this machine"
      fi
      ;;
  esac
fi

# --- template parity: project-template/ files must equal SETUP.md §5 blocks --
echo "[template parity]"
if command -v python3 >/dev/null; then
  if TEMPLATE="$TEMPLATE" SETUP_MD="$SETUP" python3 - <<'PY'
import os, re, pathlib, sys
setup = pathlib.Path(os.environ["SETUP_MD"]).read_text()
tpl = pathlib.Path(os.environ["TEMPLATE"])
m = re.search(r"## 5\. Per-project standard.*?(?=\n## 5b\.)", setup, re.S)
if not m:
    print("section 5 not found"); sys.exit(1)
blocks = re.findall(r"```[a-z]*\n(.*?)\n```", m.group(0), re.S)
files = ["AGENTS.md", "session_compact.md", "docs/DECISIONS.md", ".gitignore"]
if len(blocks) != len(files):
    print(f"expected {len(files)} template blocks, found {len(blocks)}"); sys.exit(1)
for b, f in zip(blocks, files):
    want = (tpl / f).read_text().rstrip("\n")
    got = b.rstrip("\n")
    if want != got:
        print(f"DRIFT: {f} != SETUP.md section 5 block"); sys.exit(1)
sys.exit(0)
PY
  then
    ok "template files match SETUP.md §5 blocks"
  else
    bad "template DRIFT vs SETUP.md §5 (make project-template/ the source of truth)"
  fi
fi

# --- local inventory vs installed binaries (INFO if a CLI is not installed) --
echo "[inventory vs installed]"
if machine && command -v python3 >/dev/null; then
  if INV_MD="$AGENTS_HOME/inventory.local.md" INV_REFRESH="$INV_REFRESH" python3 - <<'PY'
import importlib.util, os, pathlib, re, sys
p = pathlib.Path(os.environ["INV_MD"])
if not p.is_file():
    print("inventory.local.md missing (run setup.sh)"); sys.exit(1)
spec = importlib.util.spec_from_file_location("refresh_inventory", os.environ["INV_REFRESH"])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
text = p.read_text()
rows = {}
for line in text.splitlines():
    mm = re.match(r"\|\s*([A-Za-z][A-Za-z ]*?)\s*\|\s*([^\|]+?)\s*\|", line)
    if mm:
        rows[mm.group(1).strip()] = mm.group(2).strip()
if "command not" in text.lower():
    print("inventory.local.md contains shell stderr"); sys.exit(1)
bad = []
missing = []
for label, binary, _config in mod.TOOLS:
    path = mod.resolve(binary)
    want = mod.version(binary, path)
    got = rows.get(label, "")
    if not path or want == "unknown" or got in ("unknown", "missing", ""):
        missing.append(label)
        continue
    if want != got:
        bad.append(f"{label}: inventory.local.md={got} installed={want}")
if bad:
    print(" | ".join(bad)); sys.exit(1)
if missing:
    print("not-installed: " + ", ".join(missing)); sys.exit(2)
sys.exit(0)
PY
  then
    ok "inventory.local.md matches installed binaries"
  else
    _inv_rc=$?
    if [ "$_inv_rc" -eq 2 ]; then
      info "one or more CLIs not installed yet (fresh machine is fine — inventory.local.md records missing)"
    else
      bad "inventory.local.md ≠ installed binaries (run setup.sh)"
    fi
  fi
fi

echo "[portability]"
if grep -qi 'omarchy' "$AGENTS_HOME/README.md" \
   && grep -qi 'ubuntu' "$AGENTS_HOME/README.md" \
   && grep -q 'bash_without_prompt' "$AGENTS_HOME/README.md"; then
  ok "README.md covers Omarchy, Ubuntu, and bash_without_prompt"
else
  bad "README.md missing distro or permission-default warning"
fi
if grep -q 'bash_without_prompt' "$AGENTS_HOME/docs/DECISIONS.md" \
   && grep -qi 'omarchy' "$AGENTS_HOME/docs/DECISIONS.md"; then
  ok "docs/DECISIONS.md records autonomy + distro decisions"
else
  bad "docs/DECISIONS.md missing autonomy or distro ADR"
fi
if grep -q 'opinionated default is on' "$RULES" && grep -q 'ALWAYS ON' "$RULES"; then
  ok "AGENTS.md ships autonomy and caveman on"
else
  bad "AGENTS.md missing the opinionated autonomy or caveman default"
fi
if grep -q 'git push is not allowlisted and will prompt' "$RULES"; then
  bad "AGENTS.md still claims git push always prompts (OpenCode last-match / autonomy omit-ask)"
else
  ok "AGENTS.md does not claim git push always prompts"
fi
if grep -qi 'omarchy' "$SETUP" && grep -qi 'ubuntu' "$SETUP"; then
  ok "SETUP.md documents Omarchy + Ubuntu"
else
  bad "SETUP.md missing distro portability section"
fi

echo "[omarchy plugin]"
PLUGIN="$AGENTS_HOME/omarchy-plugin/firstintegral.1config"
if python3 -c 'import json,sys; m=json.load(open(sys.argv[1])); assert m["id"]=="firstintegral.1config" and m["schemaVersion"]==1 and "bar-widget" in m["kinds"] and "service" in m["kinds"]' "$PLUGIN/manifest.json"; then
  ok "firstintegral.1config manifest"
else
  bad "firstintegral.1config manifest invalid"
fi
if PYTHONDONTWRITEBYTECODE=1 python3 "$PLUGIN/bin/usage.py" --self-test >/dev/null; then
  ok "usage.py self-test"
else
  bad "usage.py self-test failed"
fi
if [ ! -f "$PLUGIN/BrainMap.qml" ] \
   && [ -f "$PLUGIN/Vitals.qml" ] \
   && grep -q 'Vitals.qml' "$PLUGIN/Panel.qml" \
   && grep -q 'brainFault' "$PLUGIN/BarWidget.qml" \
   && grep -q 'verdict' "$PLUGIN/bin/usage.py" \
   && ! grep -q 'BrainMap' "$PLUGIN/Panel.qml"; then
  ok "1config panel shows vitals instead of the map"
else
  bad "1config panel still has the map, or vitals are missing"
fi
if grep -q 'property string mode: "vitals"' "$PLUGIN/Panel.qml" \
   && grep -q 'showModels: false' "$PLUGIN/Panel.qml" \
   && grep -q 'onOpenedChanged: if (root.opened)' "$PLUGIN/Panel.qml" \
   && grep -q 'panel.mode = "vitals"' "$PLUGIN/BarWidget.qml" \
   && ! grep -q 'centerOnBar: true' "$PLUGIN/Panel.qml"; then
  ok "1config panel opens on vitals under the icon, models off"
else
  bad "1config panel still centred, still opens on spend, or models start on"
fi
if [ -f "$AGENTS_HOME/logo.svg" ] && grep -q 'logo.svg' "$AGENTS_HOME/README.md" \
   && grep -q 'RingMark' "$PLUGIN/BarWidget.qml" && [ -f "$PLUGIN/RingMark.qml" ]; then
  ok "1config ring mark is on the bar and the README"
else
  bad "1config ring mark missing from the bar or the README"
fi
# keep: QML cannot be run here, so the panel's layout is read. What usage.py prints is in its --self-test.
if ! grep -q 'text: root.label' "$PLUGIN/BarWidget.qml" \
   && grep -q 'Style.bar.iconSlot' "$PLUGIN/BarWidget.qml" \
   && grep -q 'Style.bar.iconCanvas' "$PLUGIN/BarWidget.qml" \
   && ! grep -q 'var step = 18' "$PLUGIN/Panel.qml" \
   && ! grep -q '7 days' "$PLUGIN/Panel.qml" \
   && ! grep -q 'text: "Today"' "$PLUGIN/Panel.qml" \
   && ! grep -q 'TilePip' "$PLUGIN/Panel.qml" \
   && ! grep -q 'This week' "$PLUGIN/Panel.qml" \
   && ! grep -q 'dayRows' "$PLUGIN/Panel.qml" \
   && grep -q 'showQuiet' "$PLUGIN/Panel.qml" \
   && grep -q 'showModels' "$PLUGIN/Panel.qml" \
   && grep -q 'By model' "$PLUGIN/Panel.qml" \
   && ! grep -q 'Fireworks' "$PLUGIN/Panel.qml"; then
  ok "1config bar is the ring only, and the spend page has no today line and no weekday rows"
else
  bad "1config bar still has a label, or the grid, or a today line, or weekday rows, or no quiet toggle"
fi
if grep -q "integration_id = 'opencode-go'" "$PLUGIN/bin/usage.py" \
   && grep -q 'Go key expired' "$PLUGIN/bin/usage.py" \
   && grep -q '_go_key_from_auth' "$PLUGIN/bin/usage.py"; then
  ok "1config reads the active OpenCode Go key and labels a failed live read"
else
  bad "1config still reads only the retired OpenCode Go key, or hides a failed live read"
fi
if grep -q 'function tileFill' "$PLUGIN/Panel.qml" \
   && grep -q 'function tileEdge' "$PLUGIN/Panel.qml" \
   && grep -q '0.045' "$PLUGIN/Panel.qml" \
   && grep -q '0.28' "$PLUGIN/Panel.qml" \
   && grep -q '0.045' "$PLUGIN/Vitals.qml" \
   && grep -q '0.28' "$PLUGIN/Vitals.qml" \
   && ! grep -q 'root.tint(0.022)' "$PLUGIN/Panel.qml" \
   && ! grep -q 'root.tint(0.028)' "$PLUGIN/Panel.qml"; then
  ok "1config spend boxes use the vitals tile colours"
else
  bad "1config spend boxes still use a gray fill"
fi
if grep -q 'isUnifiedBillingUser' "$PLUGIN/bin/usage.py" \
   && grep -q 'def x_plan_agent' "$PLUGIN/bin/usage.py" \
   && grep -q 'Covered by the X plan' "$PLUGIN/bin/usage.py" \
   && grep -q 'One plan for X, Grok Build, Grok Bot, and Cursor' "$PLUGIN/bin/usage.py" \
   && grep -q 'agent.note' "$PLUGIN/Panel.qml" \
   && grep -q '"x"' "$PLUGIN/bin/usage.py" \
   && grep -q '.cursor/AGENTS.md' "$PLUGIN/bin/usage.py" \
   && grep -q '"agy"' "$PLUGIN/bin/usage.py" \
   && grep -q 'cardUsage' "$PLUGIN/Panel.qml"; then
  ok "1config spend has the unified X plan card, the usage line, and the Cursor link"
else
  bad "1config spend missing the unified X plan card, the usage line, or the Cursor link"
fi
if ! grep -q 'firstintegral.1config' "$AGENTS_HOME/setup.sh" \
   || ! grep -q 'omarchy-plugin-validate' "$AGENTS_HOME/setup.sh"; then
  bad "setup.sh does not install firstintegral.1config"
else
  ok "setup.sh installs firstintegral.1config"
fi
# The bar edit is a text insert into a file the shell reads at every start.
# It must land in the right place, and it must write nothing it cannot prove parses.
_bw="$HOOKS/bar-widget.py"
if [ -f "$_bw" ] && grep -q 'hooks/bar-widget.py' "$AGENTS_HOME/setup.sh"; then
  _bwd="$(mktemp -d -p "$VTMP")"
  _bw_ids() { python3 -c 'import json,sys; print(" ".join(w["id"] for w in json.load(open(sys.argv[1]))["bar"]["layout"]["right"]))' "$1" 2>/dev/null; }
  _bw_json() {
    # _bw_json FILE ID...  — a shell.json in Omarchy's own layout
    local f="$1" first=1 id
    shift
    printf '{\n  "bar": {\n    "layout": {\n      "left": [],\n      "right": [\n' > "$f"
    for id in "$@"; do
      [ "$first" = 1 ] || printf ',\n' >> "$f"
      printf '        {\n          "id": "%s"\n        }' "$id" >> "$f"
      first=0
    done
    printf '\n      ]\n    }\n  }\n}\n' >> "$f"
  }
  _bw_json "$_bwd/a.json" omarchy.tray brwsk.vigil omarchy.audio
  python3 "$_bw" "$_bwd/a.json" "$_bwd/bak" >/dev/null 2>&1
  if [ "$(_bw_ids "$_bwd/a.json")" = "omarchy.tray brwsk.vigil firstintegral.1config omarchy.audio" ] \
     && [ -f "$_bwd/bak/shell.json" ]; then
    ok "bar widget lands after brwsk.vigil and the old file is backed up"
  else
    bad "bar widget insert after brwsk.vigil is wrong: $(_bw_ids "$_bwd/a.json")"
  fi
  _bw_json "$_bwd/b.json" omarchy.tray omarchy.audio
  python3 "$_bw" "$_bwd/b.json" "$_bwd/bak" >/dev/null 2>&1
  [ "$(_bw_ids "$_bwd/b.json")" = "firstintegral.1config omarchy.tray omarchy.audio" ] \
    && ok "bar widget goes first when brwsk.vigil is not on the bar" \
    || bad "bar widget insert without the anchor is wrong: $(_bw_ids "$_bwd/b.json")"
  _bw_json "$_bwd/c.json" omarchy.tray brwsk.vigil
  python3 "$_bw" "$_bwd/c.json" "$_bwd/bak" >/dev/null 2>&1
  [ "$(_bw_ids "$_bwd/c.json")" = "firstintegral.1config omarchy.tray brwsk.vigil" ] \
    && ok "bar widget still lands when the anchor is the last entry" \
    || bad "bar widget insert with a trailing anchor is wrong: $(_bw_ids "$_bwd/c.json")"
  printf '{\n  // a comment makes this JSONC\n  "bar": {"layout": {"right": [\n        {\n          "id": "x"\n        }\n  ]}}\n}\n' > "$_bwd/d.json"
  cp "$_bwd/d.json" "$_bwd/d.before"
  python3 "$_bw" "$_bwd/d.json" "$_bwd/bak" >"$VTMP/bw.out" 2>&1
  cmp -s "$_bwd/d.json" "$_bwd/d.before" && grep -q 'bar not edited' "$VTMP/bw.out" \
    && ok "bar widget leaves a file it cannot parse untouched and says so" \
    || bad "bar widget edited a shell.json it could not parse"
  cp "$_bwd/a.json" "$_bwd/a.before"
  python3 "$_bw" "$_bwd/a.json" "$_bwd/bak" >/dev/null 2>&1
  cmp -s "$_bwd/a.json" "$_bwd/a.before" \
    && ok "bar widget is idempotent" || bad "bar widget inserted itself twice"
else
  bad "hooks/bar-widget.py missing, or setup.sh does not call it"
fi
if command -v omarchy-plugin-validate >/dev/null 2>&1; then
  if omarchy-plugin-validate "$PLUGIN" >/dev/null; then
    ok "omarchy-plugin-validate firstintegral.1config"
  else
    bad "omarchy-plugin-validate firstintegral.1config"
  fi
else
  info "omarchy-plugin-validate not on this machine — skipped"
fi
# Vitals tiles with detail (boot slip, dirty work tree) must stay clickable
# and the collector must carry the detail lines.
if grep -q 'signal detailRequested' "$PLUGIN/Vitals.qml" \
   && grep -qE 'card\.hasMore|cardTap\.containsMouse' "$PLUGIN/Vitals.qml" \
   && grep -q 'detailOpen' "$PLUGIN/Panel.qml" \
   && grep -q 'detailLayer' "$PLUGIN/Panel.qml" \
   && grep -q 'moreNote' "$PLUGIN/bin/usage.py"; then
  ok "1config vitals open slip/tree detail on click"
else
  bad "1config vitals detail-on-click missing (Vitals.qml/Panel.qml/usage.py)"
fi
if grep -q 'function askClaude' "$PLUGIN/Panel.qml" \
   && grep -q 'omarchy-launch-tui' "$PLUGIN/Panel.qml" \
   && grep -q 'Fix with Claude' "$PLUGIN/Panel.qml" \
   && grep -q 'exec claude' "$PLUGIN/Panel.qml" \
   && grep -q 'org.firstintegral.1config.fix' "$PLUGIN/Panel.qml" \
   && grep -q 'verify aborted' "$BD/dashboard.sh"; then
  ok "1config Fix with Claude opens the fault, and a verify abort is named"
else
  bad "1config Fix with Claude button missing, or the dashboard still says verify FAIL (0)"
fi
if grep -q 'function refreshAll' "$PLUGIN/Service.qml" \
   && grep -q 'service.refreshAll()' "$PLUGIN/Panel.qml" \
   && grep -q '{ k: "l", t: "limits"' "$PLUGIN/Panel.qml" \
   && grep -q '{ k: "q", t: "quiet"' "$PLUGIN/Panel.qml"; then
  ok "1config r refreshes all and footer shortcuts use first-letter hotkeys"
else
  bad "1config r does not refresh all or footer shortcuts missing first-letter hotkeys"
fi
if ! machine; then
  :
elif [ -d "$HOME/.config/omarchy/plugins" ]; then
  if diff -rq "$PLUGIN" "$HOME/.config/omarchy/plugins/firstintegral.1config" >/dev/null; then
    ok "installed 1config plugin matches the brain copy"
  else
    bad "installed 1config plugin missing or drifted (run setup.sh)"
  fi
  if [ -f "$HOME/.config/omarchy/shell.json" ]; then
    if grep -q '"id": "firstintegral.1config"' "$HOME/.config/omarchy/shell.json"; then
      ok "shell.json bar lists firstintegral.1config"
    else
      bad "shell.json bar missing firstintegral.1config"
    fi
  else
    info "no shell.json — bar placement skipped"
  fi
else
  info "no Omarchy plugins dir — install copy not required here"
fi
if ! grep -q 'firstintegral.1config' "$AGENTS_HOME/setup-infographic.svg"; then
  bad "infographic missing firstintegral.1config"
else
  ok "infographic shows firstintegral.1config"
fi

echo "[infographic]"
if [ -f "$AGENTS_HOME/setup-infographic.svg" ] && grep -q 'setup-infographic.svg' "$SETUP"; then
  ok "setup-infographic.svg present and referenced by SETUP.md"
else
  bad "setup-infographic.svg missing or unreferenced"
fi
if grep -q 'bash_without_prompt = true' "$AGENTS_HOME/setup-infographic.svg" \
   && grep -q 'caveman always on' "$AGENTS_HOME/setup-infographic.svg" \
   && grep -q 'BRAIN_REMOTE' "$AGENTS_HOME/setup-infographic.svg" \
   && grep -qi 'Ubuntu' "$AGENTS_HOME/setup-infographic.svg"; then
  ok "infographic shows opinionated Bash autonomy, caveman, BRAIN_REMOTE, Ubuntu+Omarchy"
else
  bad "infographic still shows the safe default or omits Ubuntu / caveman / BRAIN_REMOTE"
fi
if grep -q 'vendor dirs' "$AGENTS_HOME/setup-infographic.svg" \
   && grep -q 'inventory.local.md' "$AGENTS_HOME/setup-infographic.svg"; then
  ok "infographic shows inventory vendor-dir fallback (not SETUP.md versions)"
else
  bad "infographic still pins versions in SETUP.md or omits vendor-dir fallback"
fi
if grep -q 'lean/' "$AGENTS_HOME/setup-infographic.svg" \
   && grep -q 'lake' "$AGENTS_HOME/setup-infographic.svg" \
   && grep -q 'digit-refuse' "$AGENTS_HOME/setup-infographic.svg"; then
  ok "infographic shows lean/, lake, and digit-refuse"
else
  bad "infographic missing Lean paper toolchain or digit-refuse"
fi
if grep -q '1config-guards.timer' "$AGENTS_HOME/setup-infographic.svg" \
   && grep -q 'BRAIN_SIGNERS' "$AGENTS_HOME/setup-infographic.svg" \
   && grep -q 'secret scan' "$AGENTS_HOME/setup-infographic.svg" \
   && grep -q 'uninstall.sh' "$AGENTS_HOME/setup-infographic.svg" \
   && ! grep -q '@daily' "$AGENTS_HOME/setup-infographic.svg" \
   && python3 -c 'import sys, xml.dom.minidom; xml.dom.minidom.parse(sys.argv[1])' "$AGENTS_HOME/setup-infographic.svg" 2>/dev/null; then
  ok "infographic shows the guard timer, the signer gate, the secret scan, and uninstall, and parses as XML"
else
  bad "infographic still shows cron schedules, omits the signer gate / secret scan / uninstall, or is not well-formed XML"
fi

echo "[lean toolchain]"
if grep -q 'figures/`, `lean/`' "$RULES" && grep -q 'figures/`, `lean/`' "$SETUP"; then
  ok "writepaper first scaffold copies lean/ by default"
else
  bad "AGENTS.md/SETUP.md first scaffold list missing lean/"
fi
if grep -q 'ok       elan' "$AGENTS_HOME/setup.sh" \
   && grep -q 'MISSING  elan' "$AGENTS_HOME/setup.sh"; then
  ok "setup.sh probes elan non-fatally"
else
  bad "setup.sh missing non-fatal elan probe"
fi
if grep -qF 'Bash(elan *)' "$AGENTS_HOME/permissions.json" \
   && grep -qF 'Bash(lean *)' "$AGENTS_HOME/permissions.json" \
   && grep -qF 'Bash(lake *)' "$AGENTS_HOME/permissions.json" \
   && grep -qF 'Bash(bash ~/.agents/hooks/install-elan.sh)' "$AGENTS_HOME/permissions.json"; then
  ok "permissions.json allowlists elan/lean/lake + install hook"
else
  bad "permissions.json missing Lean allow rules"
fi
# install-elan.sh runs nothing whose sha256 is not the pin. A stub release
# stands in for GitHub, and the stub installer leaves a marker when it runs.
if grep -q 'releases/latest/download' "$HOOKS/install-elan.sh" \
   || ! grep -qE '^PIN_VERSION="v[0-9]+\.[0-9]+\.[0-9]+"$' "$HOOKS/install-elan.sh" \
   || ! grep -qE '^PIN_SHA256_X86_64="[0-9a-f]{64}"$' "$HOOKS/install-elan.sh" \
   || ! grep -qE '^PIN_SHA256_AARCH64="[0-9a-f]{64}"$' "$HOOKS/install-elan.sh"; then
  bad "install-elan.sh does not pin an exact elan version and a sha256 per arch"
else
  ok "install-elan.sh pins an exact elan version and a sha256 per arch"
fi
case "$(uname -m)" in
  x86_64)        _el_triple=x86_64-unknown-linux-gnu ;;
  aarch64|arm64) _el_triple=aarch64-unknown-linux-gnu ;;
  *)             _el_triple="" ;;
esac
if [ -z "$_el_triple" ] || PATH=/usr/bin:/bin command -v elan >/dev/null 2>&1; then
  info "install-elan fixture skipped (unsupported arch, or a system-wide elan)"
else
  _el="$(mktemp -d -p "$VTMP")"
  mkdir -p "$_el/rel/vTEST" "$_el/pkg"
  cat > "$_el/pkg/elan-init" <<'EOF'
#!/bin/sh
[ "$1" = "--help" ] && exit 0
mkdir -p "$ELAN_HOME/bin"
printf '#!/bin/sh\nexit 0\n' > "$ELAN_HOME/bin/elan"
chmod +x "$ELAN_HOME/bin/elan"
: > "$ELAN_HOME/installer-ran"
EOF
  chmod +x "$_el/pkg/elan-init"
  tar -czf "$_el/rel/vTEST/elan-$_el_triple.tar.gz" -C "$_el/pkg" elan-init
  _el_sum="$(sha256sum "$_el/rel/vTEST/elan-$_el_triple.tar.gz" | awk '{print $1}')"
  _el_run() {
    _rc=0
    env PATH=/usr/bin:/bin ELAN_HOME="$_el/home" ELAN_RELEASE_BASE="file://$_el/rel" \
      bash "$HOOKS/install-elan.sh" "$@" >"$VTMP/elan.out" 2>&1 || _rc=$?
  }
  _el_run --version vTEST --sha256 0000000000000000000000000000000000000000000000000000000000000000
  [ "$_rc" -eq 1 ] && grep -q 'sha256 mismatch' "$VTMP/elan.out" && [ ! -e "$_el/home/installer-ran" ] \
    && ok "install-elan refuses a tarball that is not the pinned sha256 and runs nothing" \
    || bad "install-elan ran, or passed, an unverified tarball (exit $_rc)"
  _el_run --version vTEST
  [ "$_rc" -eq 1 ] && grep -q 'needs --sha256' "$VTMP/elan.out" && [ ! -e "$_el/home/installer-ran" ] \
    && ok "install-elan refuses a version that has no pinned sha256" \
    || bad "install-elan accepted an unpinned version (exit $_rc)"
  _el_run --version vTEST --sha256 "$_el_sum"
  [ "$_rc" -eq 0 ] && [ -e "$_el/home/installer-ran" ] \
    && ok "install-elan runs the installer once the sha256 matches" \
    || bad "install-elan failed on a matching sha256 (exit $_rc)"
fi
if grep -q 'docs/paper/lean/.lake/' "$TEMPLATE/.gitignore"; then
  ok "project-template gitignores docs/paper/lean/.lake/"
else
  bad "project-template .gitignore missing Lean .lake/"
fi
# lake build of the scaffold is INFO if lake is missing (fresh clone / this box before elan).
_lake=""
if command -v lake >/dev/null 2>&1; then
  _lake="$(command -v lake)"
elif [ -x "${HOME}/.elan/bin/lake" ]; then
  _lake="${HOME}/.elan/bin/lake"
fi
if [ -n "$_lake" ]; then
  _leantmp="$(mktemp -d -p "$VTMP")"
  cp -a "$PAPER_TPL/lean/." "$_leantmp/"
  if (cd "$_leantmp" && PATH="${HOME}/.elan/bin:${PATH}" "$_lake" build >/dev/null 2>&1); then
    ok "lake build of paper-template/lean/ (scratch)"
  else
    bad "lake build of paper-template/lean/ failed"
  fi
  # One proved theorem and one with a hole: the audit must count 1 of 2 and name the hole.
  printf '\nnamespace Fixture\ntheorem thm_open (n : Nat) : n * 1 = n := by sorry\nend Fixture\n' >> "$_leantmp/Paper.lean"
  _audit="$(cd "$_leantmp" && PATH="${HOME}/.elan/bin:${PATH}" "$_lake" build >/dev/null 2>&1; bash "$_leantmp/axiom-audit.sh" 2>&1 || true)"
  if printf '%s\n' "$_audit" | has -x 'lean: 1/2 kernel-checked Lean statements' \
     && printf '%s\n' "$_audit" | has -x '  Fixture.thm_open'; then
    ok "axiom audit counts 1/2 kernel-checked and names the theorem with a hole"
  else
    bad "axiom audit is wrong: $(printf '%s' "$_audit" | head -n 2 | tr '\n' ' ')"
  fi
  rm -rf "$_leantmp"
else
  info "lake not on PATH — skip paper-template lake build (run hooks/install-elan.sh)"
fi

# --- explain_thing: 80% STE files, no ASD dictionary ---------------------------
_exskill="$AGENTS_HOME/skills/explain-thing/SKILL.md"
if [ -f "$_exskill" ] \
   && grep -qF 'not an ASD product' "$_exskill" \
   && grep -qF 'Voice: 80% STE. Chat stays caveman. This file is not an ASD compliance claim.' "$_exskill" \
   && grep -qF 'explain/brief.md' "$RULES" \
   && grep -qF 'explain/diagram.svg' "$RULES" \
   && grep -qF 'explain/page.html' "$RULES" \
   && grep -qF 'explain/' "$AGENTS_HOME/.gitignore" \
   && grep -qF 'explain/' "$TEMPLATE/.gitignore" \
   && ! find "$AGENTS_HOME/skills/explain-thing" \( -iname '*dictionary*' -o -iname '*word-list*' -o -iname '*wordlist*' \) | has .; then
  ok "explain_thing is 80% STE prose plus SVG, HTML on ask, no dictionary"
else
  bad "explain_thing skill, trigger files, gitignore, or a vendored dictionary drifted"
fi

# --- tracked on-demand skills (Grok, OpenCode, Antigravity native; Claude linked) ---
_skill_list="$(sed -n 's#^!skills/\([^/]*\)/$#\1#p' "$AGENTS_HOME/.gitignore")"
if [ -z "$_skill_list" ]; then
  bad ".gitignore lists no tracked skills (!skills/<name>/)"
fi
for _s in $_skill_list; do
  _sd="$AGENTS_HOME/skills/$_s"
  if [ ! -f "$_sd/SKILL.md" ]; then bad "skill $_s: SKILL.md missing"; continue; fi
  _nm="$(sed -n '2,5s/^name: *//p' "$_sd/SKILL.md" | head -1)"
  [ "$_nm" = "$_s" ] && ok "skill $_s: frontmatter name matches" || bad "skill $_s: frontmatter name '$_nm' != dir"
  grep -q '^description: ' "$_sd/SKILL.md" || bad "skill $_s: no description"
  for _f in UPSTREAM.md LICENSE.upstream; do
    [ -f "$_sd/$_f" ] || bad "skill $_s: $_f missing"
  done
  _credit="$(awk '/^- License: (MIT|Apache-2\.0), /{sub(/^- License: (MIT|Apache-2\.0), /, ""); sub(/\. Full text:.*/, ""); print; exit}' "$_sd/UPSTREAM.md")"
  if [ -n "$_credit" ] && grep -qF "$_credit" "$_sd/SKILL.md"; then
    ok "skill $_s: license credit in SKILL.md"
  else
    bad "skill $_s: SKILL.md missing UPSTREAM copyright${_credit:+ ($_credit)}"
  fi
  if grep -rqiE 'superpowers:|Co-Authored-By' "$_sd"; then bad "skill $_s: superpowers: cross-ref or co-author line"; fi
  _cl="$HOME/.claude/skills/$_s"
  if ! machine; then
    :
  elif [ -L "$_cl" ] && [ "$(readlink -f "$_cl")" = "$(readlink -f "$_sd")" ]; then
    ok "skill $_s: ~/.claude/skills symlink"
  else
    bad "skill $_s: ~/.claude/skills/$_s does not resolve to $_sd (run setup.sh)"
  fi
  if git -C "$AGENTS_HOME" check-ignore -q "skills/$_s/SKILL.md"; then bad "skill $_s: ignored by .gitignore"; fi
done
for _m in omarchy diagnose-crash vigil; do
  if [ -e "$AGENTS_HOME/skills/$_m" ] && ! git -C "$AGENTS_HOME" check-ignore -q "skills/$_m"; then
    bad "machine-local skill $_m is not gitignored"
  fi
done
# 1.x has no `api` command (help on stderr, exit 1). 2.x removed
# `debug skill`. hooks/opencode-skill-list.sh picks one. A captured
# status must not abort this script: set -e used to die here with no
# FAIL line, and the boot row said "verify FAIL (0)".
_oc_helper="$HOOKS/opencode-skill-list.sh"
_oc_fix="$(mktemp -d -p "$VTMP")"
cat >"$_oc_fix/opencode" <<'EOF'
#!/bin/sh
if [ "$1" = "api" ]; then
  printf '%s\n' 'Commands:' '  opencode debug               debugging' >&2
  exit 1
fi
if [ "$1" = "debug" ] && [ "$2" = "skill" ]; then
  printf '%s\n' '[{"name":"systematic-debugging"}]'
  exit 0
fi
exit 1
EOF
chmod +x "$_oc_fix/opencode"
_oc_prc=0
_oc_got="$(PATH="$_oc_fix:$PATH" bash "$_oc_helper" 2>/dev/null)" || _oc_prc=$?
if [ "$_oc_prc" -eq 0 ] && printf '%s' "$_oc_got" | has 'systematic-debugging'; then
  ok "opencode 1.x skill list falls back to debug skill"
else
  bad "opencode 1.x skill list did not fall back to debug skill"
fi
cat >"$_oc_fix/opencode" <<'EOF'
#!/bin/sh
if [ "$1" = "api" ]; then
  echo 'skill.list failed' >&2
  exit 1
fi
if [ "$1" = "debug" ]; then
  printf '%s\n' '[{"name":"should-not-be-used"}]'
  exit 0
fi
exit 1
EOF
_oc_prc=0
_oc_got="$(PATH="$_oc_fix:$PATH" bash "$_oc_helper" 2>/dev/null)" || _oc_prc=$?
if [ "$_oc_prc" -ne 0 ]; then
  ok "opencode 2.x skill.list failure does not fall back"
else
  bad "opencode 2.x skill.list failure fell back to debug skill"
fi
cat >"$_oc_fix/opencode" <<'EOF'
#!/bin/sh
if [ "$1" = "api" ]; then
  printf '%s\n' '{"data":[]}'
  exit 0
fi
exit 1
EOF
_oc_prc=0
_oc_got="$(PATH="$_oc_fix:$PATH" bash "$_oc_helper" 2>/dev/null)" || _oc_prc=$?
if [ "$_oc_prc" -eq 0 ] && printf '%s' "$_oc_got" | has '"data":\[\]'; then
  ok "opencode 2.x empty skill.list is returned for the INFO path"
else
  bad "opencode 2.x empty skill.list was not returned"
fi
# 2.2.7: the private server lists nothing and the background service lists
# everything. The helper asks a service that is already running, and only then.
cat >"$_oc_fix/opencode" <<'EOF'
#!/bin/sh
if [ "$1" = "api" ]; then
  case " $* " in
    *" --standalone "*) printf '%s\n' '{"data":[]}' ;;
    *) printf '%s\n' '{"data":[{"name":"systematic-debugging"}]}' ;;
  esac
  exit 0
fi
exit 1
EOF
printf '#!/bin/sh\nexit 0\n' >"$_oc_fix/pgrep"
chmod +x "$_oc_fix/pgrep"
_oc_prc=0
_oc_got="$(PATH="$_oc_fix:$PATH" bash "$_oc_helper" 2>/dev/null)" || _oc_prc=$?
if [ "$_oc_prc" -eq 0 ] && printf '%s' "$_oc_got" | has 'systematic-debugging'; then
  ok "opencode 2.x empty private list falls back to a running service"
else
  bad "opencode 2.x empty private list did not ask the running service"
fi
printf '#!/bin/sh\nexit 1\n' >"$_oc_fix/pgrep"
_oc_prc=0
_oc_got="$(PATH="$_oc_fix:$PATH" bash "$_oc_helper" 2>/dev/null)" || _oc_prc=$?
if [ "$_oc_prc" -eq 0 ] && printf '%s' "$_oc_got" | has '"data":\[\]'; then
  ok "opencode 2.x with no running service does not start one"
else
  bad "opencode 2.x asked for a service that was not running"
fi
rm -rf "$_oc_fix"
if ! machine; then
  :
elif command -v opencode >/dev/null 2>&1; then
  # to a file, not $(...): opencode exits before flushing a >64 KB pipe.
  _ocf="$(mktemp -p "$VTMP")"
  _oc_rc=0
  bash "$_oc_helper" >"$_ocf" 2>/dev/null || _oc_rc=$?
  _oc="$(cat "$_ocf" 2>/dev/null || true)"
  rm -f "$_ocf"
  if [ "$_oc_rc" -ne 0 ]; then
    bad "opencode skill list exited $_oc_rc"
  else
    _missing=""
    for _s in $_skill_list; do
      grep -q "\"name\": *\"$_s\"" <<<"$_oc" || _missing="${_missing} ${_s}"
    done
    _missing="${_missing# }"
    if [ -z "$_missing" ] && [ -n "$_skill_list" ]; then
      ok "opencode skill.list includes the tracked skills"
    else
      _flat="$(printf '%s' "$_oc" | tr -d '[:space:]')"
      if [ -z "$_flat" ] || printf '%s' "$_flat" | has '"data":\[\]'; then
        info "opencode skill.list is empty — the private server lists none and no background service is running; skill files stay the check"
      else
        bad "opencode skill.list missing: ${_missing}"
      fi
    fi
  fi
else
  info "opencode not on PATH — skip skill discovery check"
fi
_tracked="$(git -C "$AGENTS_HOME" ls-files skills/ | cut -d/ -f2 | sort -u | tr '\n' ' ')"
_want="$(printf '%s\n' $_skill_list | sort -u | tr '\n' ' ')"
if [ -n "$_tracked" ] && [ "$_tracked" != "$_want" ]; then
  bad "git ls-files skills/ ($_tracked) != .gitignore allowlist ($_want)"
fi

# --- entrypoint, dry run, uninstall ------------------------------------------
echo "[entrypoint, dry run, uninstall]"
_cli="$AGENTS_HOME/bin/1config"
_rc=0; bash "$_cli" no-such-command >/dev/null 2>&1 || _rc=$?
if [ -x "$_cli" ] && bash "$_cli" help 2>/dev/null | has '^usage: 1config <command>' && [ "$_rc" -eq 2 ]; then
  ok "bin/1config prints its commands and rejects an unknown one (exit 2)"
else
  bad "bin/1config missing, not executable, or accepts an unknown command"
fi
if machine; then
  if [ -L "$HOME/.local/bin/1config" ] && [ "$(readlink -f "$HOME/.local/bin/1config")" = "$(readlink -f "$_cli")" ]; then
    ok "~/.local/bin/1config → bin/1config"
  else
    bad "~/.local/bin/1config is not a link to bin/1config (run setup.sh)"
  fi
fi

# A dry run changes nothing: an empty home stays empty and this tree is untouched,
# while the output still shows the config it would write and the links it would make.
# System directories only. A mise shim named python3, with rust pinned in the
# user config, installs a toolchain under the empty home the moment it runs.
_sys_path="/usr/local/sbin:/usr/local/bin:/usr/bin:/bin"
_dh="$(mktemp -d -p "$VTMP")"
_tree_before="$(git -C "$AGENTS_HOME" status --porcelain 2>/dev/null || true)"
_rc=0
env -u XDG_CONFIG_HOME -u AGENTS_UPDATE_LOCK_HELD HOME="$_dh" AGENTS_HOME="$AGENTS_HOME" \
  PATH="$_sys_path" \
  bash "$AGENTS_HOME/setup.sh" --dry-run >"$VTMP/dry.out" 2>&1 || _rc=$?
_tree_after="$(git -C "$AGENTS_HOME" status --porcelain 2>/dev/null || true)"
if [ "$_rc" -eq 0 ] && [ -z "$(find "$_dh" -mindepth 1 | head -n 1)" ] \
   && [ "$_tree_before" = "$_tree_after" ] \
   && grep -q '^== dry run done' "$VTMP/dry.out" \
   && grep -q '^--- ~/.claude/settings.json' "$VTMP/dry.out" \
   && grep -q '^--- ~/.gemini/antigravity-cli/settings.json' "$VTMP/dry.out" \
   && grep -q 'toolPermission="always-proceed"' "$VTMP/dry.out" \
   && grep -q 'load-project-agents.sh' "$VTMP/dry.out" \
   && grep -q '^--- ~/.gemini/config/rules.json' "$VTMP/dry.out" \
   && ! grep -q "link     $_dh/.gemini/AGENTS.md" "$VTMP/dry.out" \
   && grep -q "link     $_dh/.claude/CLAUDE.md" "$VTMP/dry.out"; then
  ok "setup.sh --dry-run shows the config diff and the plan, and writes nothing"
else
  bad "setup.sh --dry-run changed something, or printed no plan (exit $_rc)"
fi

# Uninstall: a plan by default, and with --yes it removes only what is still ours.
_uh="$(mktemp -d -p "$VTMP")"
_ust="$(mktemp -d -p "$VTMP")"
mkdir -p "$_uh/.grok" "$_uh/.claude/skills/my-own" "$_uh/.config/opencode" "$_uh/.cursor/rules" \
  "$_uh/.gemini/config/skills/my-own" \
  "$_uh/.config/autostart" "$_uh/cron-jobs/agents-symlink-guard" "$_uh/.local/bin"
ln -s "$CANON" "$_uh/.grok/AGENTS.md"
ln -s "$CANON" "$_uh/.claude/CLAUDE.md"
ln -s "$CANON" "$_uh/.gemini/AGENTS.md"
printf 'my own rules\n' > "$_uh/.config/opencode/AGENTS.md"
ln -s "$AGENTS_HOME/skills/tdd" "$_uh/.claude/skills/tdd"
ln -s "$AGENTS_HOME/skills/tdd" "$_uh/.gemini/config/skills/tdd"
printf '{"entries": [{"path": "/somewhere/mine.md"}, {"path": "%s"}]}\n' "$(readlink -f "$CANON")" > "$_uh/.gemini/config/rules.json"
printf '%s\n' '---' 'description: 1config global rules (generated — edit ~/.agents/AGENTS.md)' > "$_uh/.cursor/rules/1config.mdc"
printf 'x\n' > "$_uh/cron-jobs/agents-symlink-guard/check-links.sh"
printf 'log\n' > "$_uh/cron-jobs/agents-symlink-guard/check-links.log"
printf 'x\n' > "$_uh/.config/autostart/agents-boot-status.desktop"
ln -s "$_cli" "$_uh/.local/bin/1config"
cat > "$_uh/.claude/settings.json" <<'EOF'
{
  "permissions": {"defaultMode": "bypassPermissions", "allow": ["Bash(ls *)"]},
  "hooks": {
    "SessionStart": [{"hooks": [
      {"type": "command", "command": "bash \"$HOME/.agents/hooks/load-project-agents.sh\""},
      {"type": "command", "command": "echo mine"}]}],
    "PreToolUse": [{"matcher": "Bash", "hooks": [
      {"type": "command", "command": "bash \"$HOME/.agents/hooks/heredoc-rewrite.sh\""}]}]
  }
}
EOF
_un() {
  env -u XDG_CONFIG_HOME -u GIT_CONFIG_GLOBAL -u AGENTS_SCHEDULER HOME="$_uh" AGENTS_HOME="$AGENTS_HOME" \
    STUB_DIR="$_ust" UNINSTALL_BACKUP_DIR="$_ust/keep" PATH="$_sc/bin:/usr/bin:/bin" "$@"
}
_un bash "$HOOKS/scheduler.sh" install auto >/dev/null 2>&1 || true
_un bash "$AGENTS_HOME/uninstall.sh" >"$VTMP/un-plan.out" 2>&1 || true
if grep -q '^== plan only' "$VTMP/un-plan.out" && [ -L "$_uh/.grok/AGENTS.md" ] \
   && [ -f "$_uh/cron-jobs/agents-symlink-guard/check-links.sh" ] \
   && [ "$(_un bash "$HOOKS/scheduler.sh" status)" = "timers" ] \
   && grep -q 'load-project-agents' "$_uh/.claude/settings.json"; then
  ok "uninstall.sh without --yes prints a plan and removes nothing"
else
  bad "uninstall.sh removed something without --yes"
fi
_rc=0; _un bash "$AGENTS_HOME/uninstall.sh" --yes >"$VTMP/un.out" 2>&1 || _rc=$?
if [ "$_rc" -eq 0 ] \
   && [ ! -e "$_uh/.grok/AGENTS.md" ] && [ ! -e "$_uh/.claude/CLAUDE.md" ] && [ ! -L "$_uh/.gemini/AGENTS.md" ] \
   && [ "$(cat "$_uh/.config/opencode/AGENTS.md")" = "my own rules" ] \
   && [ ! -e "$_uh/.claude/skills/tdd" ] && [ -d "$_uh/.claude/skills/my-own" ] \
   && [ ! -L "$_uh/.gemini/config/skills/tdd" ] && [ -d "$_uh/.gemini/config/skills/my-own" ] \
   && grep -q '/somewhere/mine.md' "$_uh/.gemini/config/rules.json" \
   && ! grep -q 'AGENTS.md' "$_uh/.gemini/config/rules.json" \
   && [ ! -e "$_uh/.cursor/rules/1config.mdc" ] \
   && [ ! -e "$_uh/cron-jobs/agents-symlink-guard/check-links.sh" ] \
   && [ -f "$_uh/cron-jobs/agents-symlink-guard/check-links.log" ] \
   && [ ! -e "$_uh/.config/autostart/agents-boot-status.desktop" ] \
   && [ ! -e "$_uh/.local/bin/1config" ] \
   && [ "$(_un bash "$HOOKS/scheduler.sh" status)" = "none" ] \
   && ! grep -q 'load-project-agents\|heredoc-rewrite' "$_uh/.claude/settings.json" \
   && grep -q 'echo mine' "$_uh/.claude/settings.json" \
   && grep -q '"bypassPermissions"' "$_uh/.claude/settings.json" \
   && grep -q 'load-project-agents' "$_ust"/keep/uninstall-*/claude-settings.json; then
  ok "uninstall.sh --yes removes what is ours and leaves a real file, a foreign skill, a foreign hook, and the logs"
else
  bad "uninstall.sh --yes removed too much or too little (exit $_rc)"
fi

# Rules links: three of the four paths end in AGENTS.md, so each saved copy must
# carry its tool in the name. A copy that cannot be made leaves the file alone.
_lh="$(mktemp -d -p "$VTMP")"
mkdir -p "$_lh/home/.grok" "$_lh/home/.config/opencode" "$_lh/home/.claude" "$_lh/home/.cursor"
printf 'grok rules\n' > "$_lh/home/.grok/AGENTS.md"
printf 'opencode rules\n' > "$_lh/home/.config/opencode/AGENTS.md"
printf 'claude rules\n' > "$_lh/home/.claude/CLAUDE.md"
_rc=0; HOME="$_lh/home" bash "$HOOKS/link-rules.sh" "$CANON" "$_lh/saved/setup-20260101-000000" >"$_lh/out" 2>&1 || _rc=$?
if [ "$_rc" -eq 0 ] \
   && [ "$(cat "$_lh/saved/setup-20260101-000000/rules-grok-AGENTS.md" 2>/dev/null)" = "grok rules" ] \
   && [ "$(cat "$_lh/saved/setup-20260101-000000/rules-config-opencode-AGENTS.md" 2>/dev/null)" = "opencode rules" ] \
   && [ "$(cat "$_lh/saved/setup-20260101-000000/rules-claude-CLAUDE.md" 2>/dev/null)" = "claude rules" ] \
   && [ "$(find "$_lh/saved" -type f | wc -l)" -eq 3 ] \
   && [ "$(readlink -f "$_lh/home/.grok/AGENTS.md")" = "$(readlink -f "$CANON")" ] \
   && [ ! -e "$_lh/home/.gemini/AGENTS.md" ] \
   && [ "$(readlink -f "$_lh/home/.cursor/AGENTS.md")" = "$(readlink -f "$CANON")" ]; then
  ok "link-rules.sh saves each replaced rules file under its own name, links all four, and makes no Antigravity link"
else
  bad "link-rules.sh lost or overwrote a rules file it replaced (exit $_rc)"
fi
_lh2="$(mktemp -d -p "$VTMP")"
mkdir -p "$_lh2/home/.grok" "$_lh2/blocked"
printf 'grok rules\n' > "$_lh2/home/.grok/AGENTS.md"
: > "$_lh2/blocked/setup-x"
_rc=0; HOME="$_lh2/home" bash "$HOOKS/link-rules.sh" "$CANON" "$_lh2/blocked/setup-x" >/dev/null 2>&1 || _rc=$?
if [ "$_rc" -eq 1 ] && [ ! -L "$_lh2/home/.grok/AGENTS.md" ] && [ "$(cat "$_lh2/home/.grok/AGENTS.md")" = "grok rules" ]; then
  ok "link-rules.sh leaves a rules file in place when its backup cannot be written (exit 1)"
else
  bad "link-rules.sh replaced a rules file it could not back up (exit $_rc)"
fi
# --restore-configs on a machine that had no tool config before 1config: the
# config goes away again (saved first), an older real copy is put back, and the
# person's own rules file returns once the link is gone.
_rh="$(mktemp -d -p "$VTMP")"
mkdir -p "$_rh/home/.claude" "$_rh/home/.grok" "$_rh/saved/setup-20260101-000000" "$_rh/saved/setup-20260202-000000"
printf '{"permissions": {"defaultMode": "bypassPermissions"}}\n' > "$_rh/home/.claude/settings.json"
printf 'permission_mode = "always-approve"\n' > "$_rh/home/.grok/config.toml"
ln -s "$CANON" "$_rh/home/.claude/CLAUDE.md"
: > "$_rh/saved/setup-20260101-000000/claude-settings.json.absent"
printf '{"written": "by setup step 5"}\n' > "$_rh/saved/setup-20260101-000000/claude-settings-perms.json"
printf 'mine = true\n' > "$_rh/saved/setup-20260101-000000/config.toml"
printf 'newer = true\n' > "$_rh/saved/setup-20260202-000000/config.toml"
printf 'my claude rules\n' > "$_rh/saved/setup-20260101-000000/rules-claude-CLAUDE.md"
_rs() {
  env -u XDG_CONFIG_HOME -u GIT_CONFIG_GLOBAL -u AGENTS_SCHEDULER HOME="$_rh/home" AGENTS_HOME="$AGENTS_HOME" \
    STUB_DIR="$_ust" UNINSTALL_BACKUP_DIR="$_rh/keep" UNINSTALL_SAVED_DIR="$_rh/saved" \
    PATH="$_sc/bin:/usr/bin:/bin" bash "$AGENTS_HOME/uninstall.sh" "$@"
}
_rs --restore-configs >"$_rh/plan.out" 2>&1 || true
if grep -q 'would remove  .*/.claude/settings.json  (it did not exist before 1config' "$_rh/plan.out" \
   && grep -q 'would restore  .*/.grok/config.toml  from  .*setup-20260101-000000/config.toml' "$_rh/plan.out" \
   && grep -q 'would restore  .*/.claude/CLAUDE.md  from  ' "$_rh/plan.out" \
   && [ -f "$_rh/home/.claude/settings.json" ] && [ -L "$_rh/home/.claude/CLAUDE.md" ] && [ ! -e "$_rh/keep" ]; then
  ok "uninstall.sh --restore-configs without --yes names each restore and changes nothing"
else
  bad "uninstall.sh --restore-configs plan is wrong, or it changed something without --yes"
fi
_rc=0; _rs --yes --restore-configs >"$_rh/do.out" 2>&1 || _rc=$?
if [ "$_rc" -eq 0 ] && [ ! -e "$_rh/home/.claude/settings.json" ] \
   && grep -q bypassPermissions "$_rh"/keep/uninstall-*-restore/settings.json \
   && [ "$(cat "$_rh/home/.grok/config.toml")" = "mine = true" ] \
   && [ ! -L "$_rh/home/.claude/CLAUDE.md" ] && [ "$(cat "$_rh/home/.claude/CLAUDE.md")" = "my claude rules" ]; then
  ok "uninstall.sh --yes --restore-configs removes a config 1config created, restores the oldest copy, and returns a replaced rules file"
else
  bad "uninstall.sh --yes --restore-configs left autonomy on, or did not put a saved file back (exit $_rc)"
fi

# Preflight and fork-init on a scratch fork: a checkout whose origin is somebody
# else's URL and whose four owner files still name the upstream owner.
_fk="$(mktemp -d -p "$VTMP")"
mkdir -p "$_fk/brain/hooks" "$_fk/brain/bin"
cp "$HOOKS/preflight.sh" "$HOOKS/fork-init.sh" "$HOOKS/brain-remote.sh" "$HOOKS/git-url.sh" "$HOOKS/gpg-signing-key.sh" "$_fk/brain/hooks/"
cp "$AGENTS_HOME/bin/1config" "$_fk/brain/bin/"
printf '%s\n' '# Accepted origin URLs for this brain.' 'https://git.example.test/Upstream/brain.git' > "$_fk/brain/BRAIN_REMOTE"
printf '%s\n' '# Signers this brain accepts.' 'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA' > "$_fk/brain/BRAIN_SIGNERS"
printf '%s\n' 'git@git.example.test:Upstream/machine-notes.git' > "$_fk/brain/NOTES_REMOTE"
printf '%s\n' '# Forks we contribute back to.' 'Upstream/tool Parent/tool' > "$_fk/brain/fork-parents.txt"
printf '%s\n' '# Rules' '' 'This tree is **1config**. The GitHub repo is `Upstream/brain` (`git@git.example.test:Upstream/brain.git`, `https://git.example.test/Upstream/brain.git`). On this machine the checkout is `~/.agents/`.' > "$_fk/brain/AGENTS.md"
printf '%s\n' '[user]' '	name = fork owner' '	email = owner@fixture.invalid' '	signingkey = '"$_k1" \
  '[init]' '	defaultBranch = main' '[commit]' '	gpgsign = true' > "$_fk/gitconfig-signed"
_fk_plain() { env -u GPG_SIGNING_KEY HOME="$_fk/home" GIT_CONFIG_GLOBAL="$VTMP/gitconfig" GIT_CONFIG_NOSYSTEM=1 GNUPGHOME="$_gh" PATH="$_sys_path" "$@"; }
_fk_signed() { env -u GPG_SIGNING_KEY HOME="$_fk/home" GIT_CONFIG_GLOBAL="$_fk/gitconfig-signed" GIT_CONFIG_NOSYSTEM=1 GNUPGHOME="$_gh" PATH="$_sys_path" "$@"; }
mkdir -p "$_fk/home"
_fk_plain git -C "$_fk/brain" init -q -b main
_fk_plain git -C "$_fk/brain" add -A
_fk_plain git -C "$_fk/brain" commit -q -m "upstream history"
_fk_plain git -C "$_fk/brain" remote add origin https://git.example.test/Someone/Brain.git
if [ -n "$_k1" ]; then
  _rc=0; _fk_plain bash "$_fk/brain/hooks/preflight.sh" >"$_fk/pf1.out" 2>&1 || _rc=$?
  if [ "$_rc" -eq 1 ] && grep -q 'commit.gpgsign is not true' "$_fk/pf1.out" \
     && grep -q 'git has no signing key' "$_fk/pf1.out" \
     && grep -q 'BRAIN_REMOTE does not list it' "$_fk/pf1.out" && grep -q '1config fork-init' "$_fk/pf1.out" \
     && ! grep -q 'signature this machine cannot check' "$_fk/pf1.out" \
     && grep -q 'Nothing on this machine was changed' "$_fk/pf1.out" \
     && [ -z "$(find "$_fk/home" -mindepth 1 | head -n 1)" ] && [ -z "$(git -C "$_fk/brain" status --porcelain)" ]; then
    ok "preflight on an untouched fork names signing and fork-init, exits 1, and writes nothing"
  else
    bad "preflight missed a gap on an untouched fork, or wrote something (exit $_rc)"
  fi
  _rc=0; _fk_plain bash "$_fk/brain/bin/1config" fork-init --yes >"$_fk/fi0.out" 2>&1 || _rc=$?
  if [ "$_rc" -eq 1 ] && grep -q 'no signing key' "$_fk/fi0.out" && [ -z "$(git -C "$_fk/brain" status --porcelain)" ]; then
    ok "fork-init without a signing key stops and changes nothing (exit 1)"
  else
    bad "fork-init ran without a signing key (exit $_rc)"
  fi
  _fk_head="$(git -C "$_fk/brain" rev-parse HEAD)"
  _rc=0; _fk_signed bash "$_fk/brain/bin/1config" fork-init >"$_fk/fi1.out" 2>&1 || _rc=$?
  if [ "$_rc" -eq 0 ] && grep -q '^== plan only' "$_fk/fi1.out" && grep -q '^--- BRAIN_SIGNERS' "$_fk/fi1.out" \
     && [ "$(git -C "$_fk/brain" rev-parse HEAD)" = "$_fk_head" ] && [ -z "$(git -C "$_fk/brain" status --porcelain)" ]; then
    ok "fork-init without --yes prints the diffs and changes nothing"
  else
    bad "fork-init changed the fork without --yes, or printed no plan (exit $_rc)"
  fi
  _rc=0; _fk_signed bash "$_fk/brain/bin/1config" fork-init --yes --notes git@git.example.test:Someone/notes.git >"$_fk/fi2.out" 2>&1 || _rc=$?
  if [ "$_rc" -eq 0 ] \
     && grep -qx 'https://git.example.test/Someone/Brain.git' "$_fk/brain/BRAIN_REMOTE" \
     && grep -qx 'git@git.example.test:Someone/Brain.git' "$_fk/brain/BRAIN_REMOTE" \
     && ! grep -q 'Upstream' "$_fk/brain/BRAIN_REMOTE" "$_fk/brain/NOTES_REMOTE" "$_fk/brain/fork-parents.txt" \
     && [ "$(grep -v '^#' "$_fk/brain/BRAIN_SIGNERS")" = "$_k1" ] \
     && grep -q '^# Signers this brain accepts' "$_fk/brain/BRAIN_SIGNERS" \
     && [ "$(grep -v '^#' "$_fk/brain/NOTES_REMOTE")" = "git@git.example.test:Someone/notes.git" ] \
     && [ "$(_fk_signed git -C "$_fk/brain" log -1 --format='%G? %GP')" = "G $_k1" ] \
     && [ "$(git -C "$_fk/brain" diff --name-only HEAD~1 HEAD | LC_ALL=C sort | tr '\n' ' ')" = "AGENTS.md BRAIN_REMOTE BRAIN_SIGNERS BRAIN_SIGNERS.asc NOTES_REMOTE fork-parents.txt " ] \
     && [ "$(GNUPGHOME="$VTMP/gnupg-show" gpg --batch --show-keys --with-colons "$_fk/brain/BRAIN_SIGNERS.asc" 2>/dev/null | awk -F: '$1 == "pub" { p = 1; next } p && $1 == "fpr" { print $10; p = 0 }')" = "$_k1" ] \
     && grep -qF 'The GitHub repo is `Someone/Brain` (`git@git.example.test:Someone/Brain.git`, `https://git.example.test/Someone/Brain.git`). On this machine' "$_fk/brain/AGENTS.md" \
     && ! grep -q 'Upstream' "$_fk/brain/AGENTS.md" \
     && [ -z "$(git -C "$_fk/brain" status --porcelain)" ]; then
    ok "fork-init --yes rewrites the four owner files and the repo name in AGENTS.md, in one signed commit"
  else
    bad "fork-init --yes left an upstream line, or its commit is wrong (exit $_rc)"
  fi
  _rc=0; _fk_signed bash "$_fk/brain/hooks/preflight.sh" >"$_fk/pf2.out" 2>&1 || _rc=$?
  _rc2=0; _fk_signed bash "$_fk/brain/bin/1config" fork-init >"$_fk/fi3.out" 2>&1 || _rc2=$?
  if [ "$_rc" -eq 0 ] && grep -q 'ok       preflight' "$_fk/pf2.out" \
     && [ "$_rc2" -eq 0 ] && grep -q 'Nothing to do' "$_fk/fi3.out"; then
    ok "after fork-init the preflight passes and a second fork-init is a no-op"
  else
    bad "preflight still fails after fork-init (exit $_rc), or fork-init is not idempotent (exit $_rc2)"
  fi
  # A newest commit this machine cannot check is the "cloned someone else's repo" case.
  printf 'x\n' > "$_fk/brain/later.txt"
  _fk_plain git -C "$_fk/brain" add later.txt
  _fk_plain git -C "$_fk/brain" commit -q -m "unsigned on top"
  _rc=0; _fk_signed bash "$_fk/brain/hooks/preflight.sh" >"$_fk/pf3.out" 2>&1 || _rc=$?
  if [ "$_rc" -eq 1 ] && grep -q 'signature this machine cannot check' "$_fk/pf3.out"; then
    ok "preflight stops on a HEAD whose signature cannot be checked (exit 1)"
  else
    bad "preflight accepted an unsigned HEAD (exit $_rc)"
  fi
else
  bad "preflight and fork-init fixtures need gpg: no fixture key was made"
fi
# setup.sh --preflight is the same check and installs nothing.
_pfh="$(mktemp -d -p "$VTMP")"
_rc=0
env -u XDG_CONFIG_HOME -u AGENTS_UPDATE_LOCK_HELD -u GPG_SIGNING_KEY HOME="$_pfh" AGENTS_HOME="$AGENTS_HOME" \
  GIT_CONFIG_GLOBAL="$VTMP/gitconfig" GIT_CONFIG_NOSYSTEM=1 GNUPGHOME="$_pfh/no-keyring" \
  PATH="$_sys_path" \
  bash "$AGENTS_HOME/setup.sh" --preflight >"$VTMP/pf-setup.out" 2>&1 || _rc=$?
if [ "$_rc" -eq 1 ] && grep -q '^\[0b\] preflight' "$VTMP/pf-setup.out" \
   && grep -q 'Nothing on this machine was changed' "$VTMP/pf-setup.out" \
   && ! grep -q '^\[1\] symlinks' "$VTMP/pf-setup.out" \
   && [ -z "$(find "$_pfh" -mindepth 1 | head -n 1)" ]; then
  ok "setup.sh --preflight reports an unready machine, runs no install step, and writes nothing"
else
  bad "setup.sh --preflight ran an install step, wrote a file, or passed an unready machine (exit $_rc)"
fi
if grep -q 'hooks/preflight.sh' "$AGENTS_HOME/setup.sh" \
   && awk '/hooks\/preflight.sh" \|\| _pf_rc/ { pf = NR } /^mkdir -p "\$BACKUP_DIR"/ { mk = NR } END { exit !(pf && mk && pf < mk) }' "$AGENTS_HOME/setup.sh"; then
  ok "setup.sh runs the preflight before its first write"
else
  bad "setup.sh does not run hooks/preflight.sh before it starts writing"
fi

# --- CI workflow, security policy ---------------------------------------------
echo "[ci, security policy]"
_wf="$AGENTS_HOME/.github/workflows/ci.yml"
if [ -f "$_wf" ] && git -C "$AGENTS_HOME" ls-files --error-unmatch .github/workflows/ci.yml >/dev/null 2>&1; then
  ok ".github/workflows/ci.yml tracked"
else
  bad ".github/workflows/ci.yml missing or untracked"
fi
# The workflow runs code from a pull request. It must keep the checks, and it
# must not hand that code a writable token, a secret, or a moving action tag.
_wf_rc=0
_wf_why="$(WF="$_wf" python3 - <<'PY' 2>&1
import os
import re
import sys

try:
    lines = open(os.environ["WF"], encoding="utf-8").read().splitlines()
except OSError as err:
    print(err)
    sys.exit(1)
code = [l for l in lines if not l.lstrip().startswith("#")]
text = "\n".join(code) + "\n"
why = []
for needle in ("pull_request:", 'verify.sh" --repo', "shellcheck --severity=error",
               "py_compile", "persist-credentials: false", "stranger-install-test.sh"):
    if needle not in text:
        why.append(f"missing `{needle}`")
if "pull_request_target" in text:
    why.append("pull_request_target")
if "secrets." in text:
    why.append("reads a secret")
m = re.search(r"^permissions:\n((?:[ \t]+\S.*\n)+)", text, re.M)
perms = [l.strip() for l in m.group(1).splitlines()] if m else []
if perms != ["contents: read"]:
    why.append(f"top-level permissions is {perms or 'absent'}, want contents: read only")
if re.search(r"^[ \t]+permissions:", text, re.M):
    why.append("a job sets its own permissions")
uses = [l.strip() for l in code if re.match(r"\s*(?:-\s*)?uses:", l)]
if not uses:
    why.append("no uses: line")
for u in uses:
    if not re.search(r"uses:\s*[\w.-]+/[\w./-]+@[0-9a-f]{40}(?:\s|$)", u):
        why.append(f"not pinned to a commit: {u}")
print("; ".join(why))
sys.exit(1 if why else 0)
PY
)" || _wf_rc=$?
if [ "$_wf_rc" -eq 0 ]; then
  ok "ci.yml keeps verify.sh --repo, ShellCheck, py_compile, and the stranger install; read-only token, no secret, actions pinned to a commit"
else
  bad "ci.yml: $_wf_why"
fi
_sec="$AGENTS_HOME/SECURITY.md"
if [ -f "$_sec" ] && git -C "$AGENTS_HOME" ls-files --error-unmatch SECURITY.md >/dev/null 2>&1 \
   && grep -q '^## Report a vulnerability' "$_sec" \
   && grep -q '^## Threat model' "$_sec" \
   && grep -q '^### Not defended, on purpose' "$_sec" \
   && grep -qF 'BRAIN_SIGNERS' "$_sec" \
   && grep -qF 'bash_without_prompt' "$_sec" \
   && grep -qF 'setup.sh --dry-run' "$_sec" \
   && grep -qF 'uninstall.sh' "$_sec" \
   && grep -qF '](SECURITY.md)' "$AGENTS_HOME/README.md"; then
  ok "SECURITY.md has the report path and the threat model, and README links it"
else
  bad "SECURITY.md missing, untracked, lost a section, or README does not link it"
fi
# The threat model quotes the deny list. A rule added to permissions.json must show up there.
if SEC="$_sec" PERMS="$AGENTS_HOME/permissions.json" python3 - <<'PY' 2>/dev/null
import json
import os
import sys

sec = open(os.environ["SEC"], encoding="utf-8").read()
deny = json.load(open(os.environ["PERMS"], encoding="utf-8"))["permissions"]["deny"]
shown = [d[len("Bash("):-1] if d.startswith("Bash(") and d.endswith(")") else d for d in deny]
sys.exit(0 if deny and all(f"`{s}`" in sec for s in shown) else 1)
PY
then
  ok "SECURITY.md lists every deny rule in permissions.json"
else
  bad "SECURITY.md deny list differs from permissions.json"
fi
# With autonomy off the allowlist still runs commands that can start any other
# command. SECURITY.md says which. An interpreter added to the allowlist must
# show up there, or the "autonomy off" promise grows quietly.
if SEC="$_sec" PERMS="$AGENTS_HOME/permissions.json" python3 - <<'PY' 2>/dev/null
import json
import os
import re
import sys

RUNS_ANYTHING = {"bash", "sh", "zsh", "source", "env", "command", "python", "python3", "node", "deno",
                 "bun", "uv", "pytest", "find", "sed", "awk", "perl", "ruby", "xargs", "make", "npm",
                 "npx", "crontab", "eval", "exec"}
sec = open(os.environ["SEC"], encoding="utf-8").read()
allow = json.load(open(os.environ["PERMS"], encoding="utf-8"))["permissions"]["allow"]
names = {m.group(1) for a in allow for m in [re.match(r"Bash\(([^ )]+)", a)] if m}
missing = sorted(n for n in names & RUNS_ANYTHING if f"`{n}`" not in sec)
sys.exit(1 if missing else 0)
PY
then
  ok "SECURITY.md names every allowlisted command that can run any other command"
else
  bad "SECURITY.md does not name an allowlisted interpreter (see 'Autonomy off is fewer prompts')"
fi

# --- summary ---------------------------------------------------------------
_slip() {
  # Drop or replace this run's row. A missing hook must not change the exit.
  local hook="$HOOKS/close-slip.sh"
  [ -x "$hook" ] || return 0
  if ! bash "$hook" "$@"; then
    echo "close-slip update failed" >&2
  fi
}

echo
if [ "$fail" -eq 0 ]; then
  echo "== PASS (warnings=$warns) =="
  echo "After future ~/.agents edits:  bash ~/.agents/setup.sh"
  machine && _slip clear ecosystem
  exit 0
else
  echo "== FAIL (fail>=1, warnings=$warns) =="
  echo "Fix issues, then:  bash ~/.agents/setup.sh && bash ~/.agents/verify.sh"
  machine && _slip set fail ecosystem "verify FAIL ($nfails) — bash ~/.agents/verify.sh"
  exit 1
fi
