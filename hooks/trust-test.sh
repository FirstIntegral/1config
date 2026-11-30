#!/usr/bin/env bash
# trust-test.sh — fixtures for the signature gate around a pull.
#
#   bash hooks/trust-test.sh
#
# hooks/brain-sync.sh, sync.sh (its first step only), hooks/verify-incoming.sh,
# hooks/gpg-sign-check.sh, and the dots gate of boot-dashboard/dashboard.sh, against
# scratch repositories whose commits are signed for real by throwaway keys.
# One line per case: `ok <what>` or `FAIL <what>`. Exit 1 when any case fails.
# verify.sh replays the lines. No network, and no key of this machine is used.
set -uo pipefail

HOOKS="$(cd "$(dirname "$0")" && pwd -P)"
ROOT="$(cd "$HOOKS/.." && pwd -P)"
T="$(mktemp -d)"
cleanup() {
  for d in "$T"/gnupg*; do
    [ -d "$d" ] && gpgconf --homedir "$d" --kill all >/dev/null 2>&1
  done
  rm -rf "$T"
}
trap cleanup EXIT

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
fails=0
pass() { echo "ok $*"; }
fail() { echo "FAIL $*"; fails=$((fails + 1)); }

command -v gpg >/dev/null 2>&1 || { echo "FAIL the trust fixtures need gpg"; exit 1; }

printf '%s\n' '[user]' '	name = verify' '	email = verify@local' \
  '[init]' '	defaultBranch = main' '[commit]' '	gpgsign = false' \
  '[tag]' '	gpgSign = false' > "$T/gitconfig"
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
unset GIT_DIR GIT_WORK_TREE GPG_SIGNING_KEY

# K1 is a listed signer. K2 is not.
GH="$T/gnupg"
mkdir -m 700 "$GH"
newkey() {  # newkey HOME UID -> fingerprint
  GNUPGHOME="$1" gpg --batch --quiet --pinentry-mode loopback --passphrase '' \
    --quick-generate-key "$2" ed25519 sign never >/dev/null 2>&1 || true
  GNUPGHOME="$1" gpg --batch --list-secret-keys --with-colons "$2" 2>/dev/null \
    | awk -F: '$1 == "fpr" { print $10; exit }'
}
K1="$(newkey "$GH" 'fixture-one <one@fixture.invalid>')"
K2="$(newkey "$GH" 'fixture-two <two@fixture.invalid>')"
[ -n "$K1" ] && [ -n "$K2" ] || { echo "FAIL the trust fixtures could not make their keys"; exit 1; }
printf '%s\n' "$K1" > "$T/signers"

# commit REPO KEY|- MESSAGE [GNUPGHOME]
commit() {
  local repo="$1" key="$2" msg="$3" home="${4:-$GH}"
  printf '%s\n' "$msg" >> "$repo/f-$RANDOM.txt"
  git -C "$repo" add -A
  if [ "$key" = "-" ]; then
    git -C "$repo" commit -q -m "$msg"
  else
    GNUPGHOME="$home" git -C "$repo" -c user.signingkey="$key" commit -q -S -m "$msg"
  fi
}

# A scratch brain: an origin, a seed clone that pushes to it, and the checkout under test.
new_brain() {
  local r
  r="$(mktemp -d -p "$T")"
  git init -q --bare -b main "$r/origin.git"
  git init -q -b main "$r/seed"
  git -C "$r/seed" remote add origin "$r/origin.git"
  commit "$r/seed" "$K1" seed
  git -C "$r/seed" push -q origin main
  git clone -q "$r/origin.git" "$r/brain"
  printf '%s\n' "$r/origin.git" > "$r/brain/BRAIN_REMOTE"
  printf '%s\n' BRAIN_REMOTE > "$r/brain/.git/info/exclude"
  printf '%s\n' "$r"
}
head_of() { git -C "$1/brain" rev-parse refs/heads/main; }
# bsync ROOT — brain-sync.sh on the scratch brain. Exit code in RC, output in OUT.
bsync() {
  RC=0
  OUT="$(env AGENTS_HOME="$1/brain" GNUPGHOME="$GH" BRAIN_SIGNERS_FILE="$T/signers" \
    bash "$HOOKS/brain-sync.sh" 2>&1)" || RC=$?
}
# sync1 ROOT — sync.sh up to the end of its first step (it stops there in every case below).
sync1() {
  RC=0
  OUT="$(env AGENTS_HOME="$1/brain" GNUPGHOME="$GH" BRAIN_SIGNERS_FILE="$T/signers" \
    AGENTS_UPDATE_LOCK_HELD=1 bash "$ROOT/sync.sh" --no-setup -m fixture 2>&1)" || RC=$?
}

# --- a tag named like the branch must not stand in for it -----------------------
# The remote carries a tag `main` on an unsigned commit that is also the branch tip.
r="$(new_brain)"
commit "$r/seed" - "unsigned push"
git -C "$r/seed" tag main
git -C "$r/seed" push -q origin refs/heads/main refs/tags/main 2>/dev/null
before="$(head_of "$r")"
bsync "$r"
if [ "$RC" -eq 6 ] && [ "$(head_of "$r")" = "$before" ] && ! git -C "$r/brain" rev-parse -q --verify refs/tags/main >/dev/null; then
  pass "login pull: a remote tag named main does not hide an unsigned commit (exit 6, no tag taken)"
else
  fail "login pull: a remote tag named main hid an unsigned commit (exit $RC: $OUT)"
fi
sync1 "$r"
if [ "$RC" -eq 1 ] && printf '%s\n' "$OUT" | has 'not signed by a listed key' && [ "$(head_of "$r")" = "$before" ]; then
  pass "sync.sh: a remote tag named main does not hide an unsigned commit"
else
  fail "sync.sh: a remote tag named main hid an unsigned commit (exit $RC)"
fi

# A local tag `main` on an old commit. The branch must still follow a signed push.
r="$(new_brain)"
git -C "$r/brain" tag main
commit "$r/seed" "$K1" "signed update"
git -C "$r/seed" push -q origin main
bsync "$r"
if [ "$RC" -eq 0 ] && [ "$(head_of "$r")" = "$(git -C "$r/origin.git" rev-parse refs/heads/main)" ]; then
  pass "login pull: a local tag named main does not stop the branch from following a signed push"
else
  fail "login pull: a local tag named main was read in place of the branch (exit $RC: $OUT)"
fi

# --- diverged: the script must not hand out a merge command for unchecked commits
r="$(new_brain)"
commit "$r/brain" "$K1" "local work"
commit "$r/seed" - "unsigned push"
git -C "$r/seed" push -q origin main
before="$(head_of "$r")"
bsync "$r"
if [ "$RC" -eq 6 ] && [ "$(head_of "$r")" = "$before" ] && printf '%s\n' "$OUT" | has 'unsigned'; then
  pass "login pull: diverged with an unsigned commit on origin is a refusal (exit 6), not 'merge by hand'"
else
  fail "login pull: diverged with an unsigned commit on origin was not refused (exit $RC: $OUT)"
fi
sync1 "$r"
if [ "$RC" -eq 1 ] && printf '%s\n' "$OUT" | has 'not signed by a listed key' \
   && ! printf '%s\n' "$OUT" | has 'merge by hand, then re-run'; then
  pass "sync.sh: diverged with an unsigned commit on origin prints no merge command"
else
  fail "sync.sh: diverged with an unsigned commit on origin still says merge by hand (exit $RC)"
fi
r="$(new_brain)"
commit "$r/brain" "$K1" "local work"
commit "$r/seed" "$K1" "signed push"
git -C "$r/seed" push -q origin main
bsync "$r"
if [ "$RC" -eq 4 ]; then
  pass "login pull: diverged with signed commits on origin stays exit 4"
else
  fail "login pull: diverged with signed commits on origin (exit $RC, wanted 4)"
fi

# --- this machine's own key is a key it holds the secret half of ----------------
# A public key with the same email, imported first, must not count as "ours".
GH2="$T/gnupg-other"
GH3="$T/gnupg-mine"
mkdir -m 700 "$GH2" "$GH3"
LOOK="$(newkey "$GH2" 'look-alike <me@fixture.invalid>')"
GNUPGHOME="$GH2" gpg --batch --armor --export "$LOOK" > "$T/look.asc" 2>/dev/null
GNUPGHOME="$GH3" gpg --batch --import "$T/look.asc" >/dev/null 2>&1
MINE="$(newkey "$GH3" 'really-me <me@fixture.invalid>')"
g="$(mktemp -d -p "$T")"
git init -q -b main "$g"
commit "$g" "$MINE" base "$GH3"
base="$(git -C "$g" rev-parse HEAD)"
commit "$g" "$LOOK" "signed by the look-alike" "$GH2"
tip="$(git -C "$g" rev-parse HEAD)"
: > "$T/no-signers"
RC=0
OUT="$(env GNUPGHOME="$GH3" BRAIN_SIGNERS_FILE="$T/no-signers" GPG_SIGNING_KEY='me@fixture.invalid' \
  bash "$HOOKS/verify-incoming.sh" "$g" "$base" "$tip" 2>&1)" || RC=$?
if [ "$RC" -eq 6 ]; then
  pass "the gate: a public key that shares the signing key's email is not this machine's own key"
else
  fail "the gate: a look-alike public key was accepted as this machine's own key (exit $RC)"
fi
commit "$g" "$MINE" "signed by me" "$GH3"
RC=0
env GNUPGHOME="$GH3" BRAIN_SIGNERS_FILE="$T/no-signers" GPG_SIGNING_KEY='me@fixture.invalid' \
  bash "$HOOKS/verify-incoming.sh" "$g" "$tip" "$(git -C "$g" rev-parse HEAD)" >/dev/null 2>&1 || RC=$?
if [ "$RC" -eq 0 ]; then
  pass "the gate: a commit signed by the key this machine holds is accepted"
else
  fail "the gate: this machine's own signature was refused (exit $RC)"
fi

# --- the dots gate does not open when its fetch fails ---------------------------
d="$(mktemp -d -p "$T")"
git init -q --bare -b main "$d/origin.git"
git init -q -b main "$d/seed"
git -C "$d/seed" remote add origin "$d/origin.git"
commit "$d/seed" "$K1" seed
git -C "$d/seed" push -q origin main
git clone -q "$d/origin.git" "$d/dots"
dgate() {
  RC=0
  OUT="$(env AGENTS_HOME="$ROOT" GNUPGHOME="$GH" BRAIN_SIGNERS_FILE="$T/signers" \
    bash "$ROOT/boot-dashboard/dashboard.sh" --dots-gate "$d/dots" 2>&1)" || RC=$?
}
commit "$d/seed" - "unsigned pack change"
git -C "$d/seed" push -q origin main
dgate
if [ "$RC" -eq 6 ]; then
  pass "dots gate: an unsigned commit on the pack's origin is refused (exit 6)"
else
  fail "dots gate: an unsigned commit was let through (exit $RC: $OUT)"
fi
git -C "$d/dots" remote set-url origin "$d/gone.git"
dgate
if [ "$RC" -eq 1 ]; then
  pass "dots gate: a fetch that fails stops the sync (exit 1), so the pack's own fetch cannot run unchecked"
else
  fail "dots gate: a failed fetch let the sync go on (exit $RC: $OUT)"
fi
git -C "$d/dots" remote set-url origin "$d/origin.git"
git -C "$d/seed" reset -q --hard HEAD~1
commit "$d/seed" "$K1" "signed pack change"
git -C "$d/seed" push -q -f origin main
dgate
if [ "$RC" -eq 0 ]; then
  pass "dots gate: a signed commit passes (exit 0)"
else
  fail "dots gate: a signed commit was refused (exit $RC: $OUT)"
fi

# --- the login pull talks only to a URL on BRAIN_REMOTE -------------------------
r="$(new_brain)"
commit "$r/seed" "$K1" "signed update"
git -C "$r/seed" push -q origin main
printf '%s\n' 'https://example.invalid/someone/else.git' > "$r/brain/BRAIN_REMOTE"
before="$(head_of "$r")"
bsync "$r"
if [ "$RC" -eq 4 ] && [ "$(head_of "$r")" = "$before" ] && printf '%s\n' "$OUT" | has 'not in BRAIN_REMOTE'; then
  pass "login pull: an origin that BRAIN_REMOTE does not list is refused before any fetch (exit 4)"
else
  fail "login pull: pulled from an origin that BRAIN_REMOTE does not list (exit $RC: $OUT)"
fi

# --- gpg-sign-check.sh: can a commit be signed with nobody at the keyboard --------
: > "$T/empty-gitconfig"
RC=0
env GNUPGHOME="$GH" GPG_SIGNING_KEY="$K1" bash "$HOOKS/gpg-sign-check.sh" >/dev/null 2>&1 || RC=$?
if [ "$RC" -eq 0 ]; then
  pass "gpg-sign-check.sh: a key with no passphrase signs with no prompt (exit 0)"
else
  fail "gpg-sign-check.sh: a key with no passphrase was reported as not ready (exit $RC)"
fi
GHP="$T/gnupg-locked"
mkdir -m 700 "$GHP"
GNUPGHOME="$GHP" gpg --batch --quiet --pinentry-mode loopback --passphrase 'a passphrase' \
  --quick-generate-key 'locked <locked@fixture.invalid>' ed25519 sign never >/dev/null 2>&1 || true
LOCKED="$(GNUPGHOME="$GHP" gpg --batch --list-secret-keys --with-colons locked@fixture.invalid 2>/dev/null | awk -F: '$1 == "fpr" { print $10; exit }')"
gpgconf --homedir "$GHP" --kill gpg-agent >/dev/null 2>&1
RC=0
env GNUPGHOME="$GHP" GPG_SIGNING_KEY="$LOCKED" bash "$HOOKS/gpg-sign-check.sh" >/dev/null 2>&1 || RC=$?
if [ -n "$LOCKED" ] && [ "$RC" -eq 1 ]; then
  pass "gpg-sign-check.sh: a key under a passphrase the agent does not hold is exit 1, and nothing is asked"
else
  fail "gpg-sign-check.sh: a locked key was reported as exit $RC (wanted 1)"
fi
RC=0
env -u GPG_SIGNING_KEY GNUPGHOME="$GH" GIT_CONFIG_GLOBAL="$T/empty-gitconfig" bash "$HOOKS/gpg-sign-check.sh" >/dev/null 2>&1 || RC=$?
RC2=0
env GNUPGHOME="$GH" GPG_SIGNING_KEY=0000000000000000000000000000000000000000 bash "$HOOKS/gpg-sign-check.sh" >/dev/null 2>&1 || RC2=$?
if [ "$RC" -eq 3 ] && [ "$RC2" -eq 3 ]; then
  pass "gpg-sign-check.sh: no signing key, or a key this keyring does not hold, is exit 3"
else
  fail "gpg-sign-check.sh: a missing key gave exit $RC and an unknown key exit $RC2 (wanted 3 and 3)"
fi

# --- the signing key is the one this machine is told about, never a built-in id -
sk="$(mktemp -d -p "$T")"
: > "$sk/gitconfig"
got="$(env GPG_SIGNING_KEY=0xAAAA1111 GIT_CONFIG_GLOBAL="$sk/gitconfig" bash "$HOOKS/gpg-signing-key.sh" 2>/dev/null)"
git config --file "$sk/gitconfig" user.signingkey BBBB2222
got2="$(env -u GPG_SIGNING_KEY GIT_CONFIG_GLOBAL="$sk/gitconfig" bash "$HOOKS/gpg-signing-key.sh" 2>/dev/null)"
: > "$sk/empty"
RC=0
got3="$(env -u GPG_SIGNING_KEY GIT_CONFIG_GLOBAL="$sk/empty" bash "$HOOKS/gpg-signing-key.sh" 2>/dev/null)" || RC=$?
if [ "$got" = "AAAA1111" ] && [ "$got2" = "BBBB2222" ] && [ -z "$got3" ] && [ "$RC" -eq 3 ]; then
  pass "gpg-signing-key.sh: the key is GPG_SIGNING_KEY, else user.signingkey, else none (exit 3)"
else
  fail "gpg-signing-key.sh: wrong key source (env '$got', config '$got2', none '$got3' exit $RC)"
fi

# --- a new signing subkey reaches a second machine with the commit it signed ----
# The owner adds a signing subkey. A machine that has only the old public key
# cannot check a commit that subkey signed. The public key file travels in the
# repository, and the gate imports it from the commits it is about to check,
# but only when every key in that file is already a listed signer.
GHS="$T/gnupg-owner"
GHM="$T/gnupg-machine2"
mkdir -m 700 "$GHS" "$GHM"
OWN="$(newkey "$GHS" 'owner <owner@fixture.invalid>')"
GNUPGHOME="$GHS" gpg --batch --armor --export "$OWN" > "$T/owner-old.asc"
GNUPGHOME="$GHM" gpg --batch --import "$T/owner-old.asc" >/dev/null 2>&1
GNUPGHOME="$GHS" gpg --batch --pinentry-mode loopback --passphrase '' --quick-add-key "$OWN" ed25519 sign never >/dev/null 2>&1
printf '%s\n' "$OWN" > "$T/owner-signers"
sk="$(mktemp -d -p "$T")"
git init -q -b main "$sk"
commit "$sk" "$OWN" base "$GHS"
sk_base="$(git -C "$sk" rev-parse HEAD)"
SUBID="$(GNUPGHOME="$GHS" gpg --batch --list-keys --with-colons "$OWN" | awk -F: '$1 == "sub" && $12 ~ /s/ { print $5; exit }')"
# The commit that ships the key file is signed by the new subkey itself.
GNUPGHOME="$GHS" gpg --batch --armor --export-options export-minimal --export "$OWN" > "$sk/BRAIN_SIGNERS.asc"
git -C "$sk" add BRAIN_SIGNERS.asc
GNUPGHOME="$GHS" git -C "$sk" -c user.signingkey="${SUBID}!" commit -q -S -m "ship the signers' public keys"
sk_tip="$(git -C "$sk" rev-parse HEAD)"
gate2() {
  RC=0
  OUT="$(env GNUPGHOME="$GHM" BRAIN_SIGNERS_FILE="$1" bash "$HOOKS/verify-incoming.sh" "$sk" "$sk_base" "$sk_tip" 2>&1)" || RC=$?
}
gate2 "$T/owner-signers"
if [ "$RC" -eq 0 ]; then
  pass "the gate: a commit signed by a new subkey is accepted once the key file it carries is imported"
else
  fail "the gate: a second machine cannot check a commit signed by the owner's new subkey (exit $RC: $OUT)"
fi
# The same file from a repository whose signer list does not name that key: not imported.
GHN="$T/gnupg-stranger"
mkdir -m 700 "$GHN"
: > "$T/other-signers"
printf '%s\n' "$K1" > "$T/other-signers"
RC=0
env GNUPGHOME="$GHN" BRAIN_SIGNERS_FILE="$T/other-signers" bash "$HOOKS/verify-incoming.sh" "$sk" "$sk_base" "$sk_tip" >/dev/null 2>&1 || RC=$?
if [ "$RC" -eq 6 ] && ! GNUPGHOME="$GHN" gpg --batch --list-keys "$OWN" >/dev/null 2>&1; then
  pass "the gate: a key file whose key is not a listed signer is not imported, and its commit is refused"
else
  fail "the gate: imported a key that BRAIN_SIGNERS does not list (exit $RC)"
fi

# --- a change to who the brain trusts is taken by a person ----------------------
# The commit is signed by a listed key, so the signature gate passes it. The pull
# at login still takes nothing and asks nobody. `1config pull` (--ask) asks at a
# terminal. setsid is "no terminal"; script(1) is "a person typed it".
bsync_ask_notty() {
  RC=0
  OUT="$(env AGENTS_HOME="$1/brain" GNUPGHOME="$GH" BRAIN_SIGNERS_FILE="$T/signers" \
    setsid -w bash "$HOOKS/brain-sync.sh" --ask 2>&1)" || RC=$?
}
# No TERM, as on a CI runner, and a two-minute limit: a pager or a second
# question on that terminal ends the case as a failure, not as a run that hangs.
bsync_typed() {  # bsync_typed ROOT ANSWER
  RC=0
  OUT="$(env -u TERM -u GIT_PAGER PAGER=cat AGENTS_HOME="$1/brain" GNUPGHOME="$GH" BRAIN_SIGNERS_FILE="$T/signers" \
    timeout -k 5 120 script -qec "bash $(printf '%q' "$HOOKS/brain-sync.sh") --ask" /dev/null <<<"$2" 2>&1)" || RC=$?
}
if command -v setsid >/dev/null 2>&1 && command -v script >/dev/null 2>&1; then
  r="$(new_brain)"
  commit "$r/seed" "$K1" "ordinary work"
  git -C "$r/seed" push -q origin main
  bsync "$r"
  if [ "$RC" -eq 0 ] && printf '%s' "$OUT" | has '^fast-forwarded 1 commit' \
     && [ "$(head_of "$r")" = "$(git -C "$r/origin.git" rev-parse main)" ]; then
    pass "login pull: a signed commit that changes no trust file is taken with nobody asked"
  else
    fail "login pull: an ordinary signed commit was not taken (exit $RC: $OUT)"
  fi
  printf '%s\n' "$K1" "$K2" > "$r/seed/BRAIN_SIGNERS"
  commit "$r/seed" "$K1" "add a signer"
  commit "$r/seed" "$K1" "ordinary work after it"
  git -C "$r/seed" push -q origin main
  before="$(head_of "$r")"
  bsync "$r"
  if [ "$RC" -eq 7 ] && [ "$(head_of "$r")" = "$before" ] \
     && printf '%s' "$OUT" | has 'BRAIN_SIGNERS' && printf '%s' "$OUT" | has '1config pull'; then
    pass "login pull: a signed commit that changes BRAIN_SIGNERS is not taken, and the line names the command (exit 7)"
  else
    fail "login pull: took a commit that changes BRAIN_SIGNERS with no person (exit $RC: $OUT)"
  fi
  bsync_ask_notty "$r"
  if [ "$RC" -eq 7 ] && [ "$(head_of "$r")" = "$before" ] && printf '%s' "$OUT" | has 'person-gate: held'; then
    pass "1config pull: with no terminal the trust change is held (exit 7)"
  else
    fail "1config pull: took a trust change with no terminal (exit $RC: $OUT)"
  fi
  bsync_typed "$r" "yes"
  if [ "$RC" -eq 7 ] && [ "$(head_of "$r")" = "$before" ]; then
    pass "1config pull: an answer other than the two words takes nothing (exit 7)"
  else
    fail "1config pull: a wrong answer took the trust change (exit $RC)"
  fi
  # sync.sh takes what origin has in its first step: the same hold applies there.
  RC=0
  OUT="$(env AGENTS_HOME="$r/brain" GNUPGHOME="$GH" BRAIN_SIGNERS_FILE="$T/signers" \
    AGENTS_UPDATE_LOCK_HELD=1 setsid -w bash "$ROOT/sync.sh" --no-setup -m fixture 2>&1)" || RC=$?
  if [ "$RC" -ne 0 ] && [ "$(head_of "$r")" = "$before" ] && printf '%s' "$OUT" | has 'changes who the brain trusts'; then
    pass "sync.sh: a behind brain does not take a trust change with no person"
  else
    fail "sync.sh: took an incoming trust change with no person (exit $RC: $OUT)"
  fi
  bsync_typed "$r" "change trust"
  if [ "$RC" -eq 0 ] && [ "$(head_of "$r")" = "$(git -C "$r/origin.git" rev-parse main)" ] \
     && grep -qx "$K2" "$r/brain/BRAIN_SIGNERS"; then
    pass "1config pull: the two words typed at a terminal take the trust change and what came after it"
  else
    fail "1config pull: a person at a terminal could not take the trust change (exit $RC: $OUT)"
  fi
else
  fail "the person-gate fixtures need setsid and script (util-linux)"
fi

[ "$fails" -eq 0 ]
