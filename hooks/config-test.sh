#!/usr/bin/env bash
# config-test.sh — fixtures for the scripts that edit a tool's config file.
#
#   bash hooks/config-test.sh
#
# hooks/grok-config.py, hooks/agy-config.py, and hooks/local-rules.py run on scratch files, and each
# result is read back through a parser. Until 2026-11-21 step 2 of setup.sh
# edited config.toml inline and wrote invalid TOML for the header, dotted-key,
# and inline-table cases below. One line per case: `ok <what>` or
# `FAIL <what>`. Exit 1 when any case fails. verify.sh replays the lines.
set -uo pipefail

HOOKS="$(cd "$(dirname "$0")" && pwd -P)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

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

parses() { python3 -c 'import sys, tomllib; tomllib.loads(open(sys.argv[1]).read())' "$1" 2>/dev/null; }
# switches_set FILE — the three values, read back through a TOML parser.
switches_set() {
  python3 - "$1" <<'PY' 2>/dev/null
import sys, tomllib
d = tomllib.loads(open(sys.argv[1]).read())
ok = d["compat"]["claude"]["agents"] is False and d["compat"]["claude"]["rules"] is False \
     and d["memory"]["enabled"] is False
sys.exit(0 if ok else 1)
PY
}

# --- grok-config.py switches ----------------------------------------------------
n=0
grok_case() {
  local label="$1" body="$2" keep="$3" f rc=0
  n=$((n + 1))
  f="$T/grok-$n.toml"
  printf '%s' "$body" > "$f"
  python3 "$HOOKS/grok-config.py" switches "$f" >/dev/null 2>"$T/err" || rc=$?
  if [ "$rc" -eq 0 ] && parses "$f" && switches_set "$f" && grep -qF -- "$keep" "$f"; then
    pass "$label"
  else
    fail "$label (exit $rc: $(head -c 200 "$T/err"))"
  fi
}
grok_case "grok config: no file yet gets the three switches" '' ''
grok_case "grok config: a header with a comment after it is edited in place" \
  $'[memory] # my note\nenabled = true\nmodel = "x"\n' 'model = "x"'
grok_case "grok config: an indented header is edited in place" \
  $'  [memory]\n  enabled = true\n' '[memory]'
grok_case "grok config: a dotted key at the top of the file is edited in place" \
  $'memory.enabled = true\ntheme = "dark"\n\n[ui]\nfont = 12\n' 'theme = "dark"'
grok_case "grok config: a dotted key under a parent table is edited in place" \
  $'[compat]\nclaude.agents = true\nclaude.rules = true\nother = 1\n' 'other = 1'
grok_case "grok config: a value keeps the comment after it" \
  $'[memory]\nenabled = true # was on\n' '# was on'
grok_case "grok config: the other tables and keys are kept" \
  $'[ui]\npermission_mode = "ask"\n\n[permission]\nallow = [\n  "Bash(ls)",\n]\n' '"Bash(ls)",'

# A form the line editor cannot reach must stop, and leave the file as it was.
f="$T/inline.toml"
printf 'memory = { enabled = true }\n' > "$f"
cp "$f" "$T/inline.before"
rc=0; python3 "$HOOKS/grok-config.py" switches "$f" >/dev/null 2>"$T/err" || rc=$?
if [ "$rc" -eq 1 ] && cmp -s "$f" "$T/inline.before" && grep -q 'by hand' "$T/err"; then
  pass "grok config: an inline table stops the edit, names the key, and the file is unchanged"
else
  fail "grok config: an inline table was edited into a broken file (exit $rc)"
fi
f="$T/broken.toml"
printf '[memory\nenabled = true\n' > "$f"
cp "$f" "$T/broken.before"
rc=0; python3 "$HOOKS/grok-config.py" switches "$f" >/dev/null 2>&1 || rc=$?
if [ "$rc" -eq 1 ] && cmp -s "$f" "$T/broken.before"; then
  pass "grok config: a file that does not parse is left alone (exit 1)"
else
  fail "grok config: a file that does not parse was rewritten (exit $rc)"
fi

# --check is the preflight: it writes nothing, and it names a [permission] key setup would drop.
f="$T/check.toml"
printf '[memory]\nenabled = true\n' > "$f"
cp "$f" "$T/check.before"
rc=0; python3 "$HOOKS/grok-config.py" switches "$f" --check >/dev/null 2>&1 || rc=$?
if [ "$rc" -eq 0 ] && cmp -s "$f" "$T/check.before"; then
  pass "grok config: --check passes a file it can edit and writes nothing"
else
  fail "grok config: --check wrote the file or refused a good one (exit $rc)"
fi
printf '[permission]\nallow = []\nmy_own_key = true\n' > "$f"
rc=0; python3 "$HOOKS/grok-config.py" switches "$f" --check >/dev/null 2>"$T/err" || rc=$?
if [ "$rc" -eq 1 ] && grep -q 'my_own_key' "$T/err"; then
  pass "grok config: --check names a [permission] key that setup would stop on"
else
  fail "grok config: --check passed a [permission] key that stops setup midway (exit $rc)"
fi

# --- agy-config.py: the policy in Antigravity's words ----------------------------
# Antigravity matches a shell rule as a prefix and has no exact match. An exact
# allow rule must not turn into a prefix allow. An exact ask or deny rule may.
agy_policy() {
  # agy_policy FILE BASH_ON EDIT_ON
  cat > "$1" <<EOF
{"defaults": {"bash_without_prompt": $2, "edit_without_prompt": $3},
 "permissions": {
  "allow": ["Bash(git status *)", "Bash(git branch)", "Bash(lean)", "Bash(lean *)", "Bash(env)", "Skill(tdd)", "Bash(*)"],
  "ask": ["Bash(git push)", "Bash(git push *)"],
  "deny": ["Bash(rm -rf /)", "Bash(sudo rm *)", "Bash(mkfs*)", "Bash(dd if=* of=/dev/*)"]}}
EOF
}
agy_get() { python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(json.dumps(eval(sys.argv[2], {"d": d})))' "$1" "$2" 2>/dev/null; }
agy_policy "$T/agy-off.json" false true
agy_policy "$T/agy-on.json" true true
agy_policy "$T/agy-none.json" false false
f="$T/agy-settings.json"
printf '{\n  "trustedWorkspaces": ["/w"],\n  "permissions": {"allow": ["command(curl)", "read_url(example.org)"]}\n}\n' > "$f"
rc=0; python3 "$HOOKS/agy-config.py" apply "$f" --perms "$T/agy-off.json" >/dev/null 2>"$T/err" || rc=$?
if [ "$rc" -eq 0 ] \
   && [ "$(agy_get "$f" 'd["permissions"]["allow"]')" = '["command(git status)", "command(lean)"]' ] \
   && [ "$(agy_get "$f" 'd["permissions"]["ask"]')" = '["command(git push)"]' ] \
   && [ "$(agy_get "$f" 'd["permissions"]["deny"]')" = '["command(rm -rf /)", "command(sudo rm)", "command(regex:mkfs.*)", "command(regex:dd if=.* of=/dev/.*)"]' ]; then
  pass "antigravity: Bash(X *) becomes command(X), a * inside a word becomes a regex rule, and a rule not in the policy is dropped"
else
  fail "antigravity: the translated rules are wrong (exit $rc: $(head -c 200 "$T/err"))"
fi
if ! agy_get "$f" 'd["permissions"]["allow"]' | has -e 'git branch' -e 'command(env)' -e 'Skill' -e 'command(\*)'; then
  pass "antigravity: an exact allow rule, a Skill rule, and Bash(*) are not written (a prefix would allow more)"
else
  fail "antigravity: an exact allow rule was widened into a prefix allow"
fi
if [ "$(agy_get "$f" '[d["toolPermission"], d["agentMode"], d["allowNonWorkspaceAccess"], d["trustedWorkspaces"]]')" = '["request-review", "accept-edits", false, ["/w"]]' ]; then
  pass "antigravity: Bash autonomy off asks for review, edits stay prompt-free, and the other keys are kept"
else
  fail "antigravity: the modes for Bash autonomy off are wrong, or another key was lost"
fi
cp "$f" "$T/agy.before"
rc=0; python3 "$HOOKS/agy-config.py" apply "$f" --perms "$T/agy-off.json" >/dev/null 2>&1 || rc=$?
c_rc=0; python3 "$HOOKS/agy-config.py" check "$f" --perms "$T/agy-off.json" >"$T/agy.check" 2>&1 || c_rc=$?
if [ "$rc" -eq 0 ] && cmp -s "$f" "$T/agy.before" && [ "$c_rc" -eq 0 ] && ! grep -q -e MISS "$T/agy.check"; then
  pass "antigravity: a second apply changes nothing, and check agrees"
else
  fail "antigravity: apply is not idempotent, or check reports drift on its own output (apply $rc, check $c_rc)"
fi
rc=0; python3 "$HOOKS/agy-config.py" apply "$f" --perms "$T/agy-on.json" >/dev/null 2>&1 || rc=$?
if [ "$rc" -eq 0 ] \
   && [ "$(agy_get "$f" '[d["toolPermission"], d["agentMode"], d["allowNonWorkspaceAccess"], d["permissions"]["ask"]]')" = '["always-proceed", "accept-edits", true, []]' ] \
   && [ "$(agy_get "$f" 'len(d["permissions"]["deny"])')" = 4 ]; then
  pass "antigravity: Bash autonomy on is always-proceed with no ask rule, and deny stays"
else
  fail "antigravity: the modes for Bash autonomy on are wrong, or an ask rule survived (exit $rc)"
fi
c_rc=0; python3 "$HOOKS/agy-config.py" check "$f" --perms "$T/agy-off.json" >"$T/agy.check" 2>&1 || c_rc=$?
if [ "$c_rc" -eq 1 ] && grep -q '^MISS	antigravity	' "$T/agy.check" && grep -q '^MODEMISS	antigravity-toolPermission	' "$T/agy.check"; then
  pass "antigravity: check names a drifted list and a drifted mode (exit 1)"
else
  fail "antigravity: check passed a file that does not match the policy (exit $c_rc)"
fi
# The CLI saves only values that differ from its defaults. A missing key is its default.
printf '{"agentMode": "", "permissions": {"allow": ["command(git status)", "command(lean)"], "ask": ["command(git push)"], "deny": ["command(rm -rf /)", "command(sudo rm)", "command(regex:mkfs.*)", "command(regex:dd if=.* of=/dev/.*)"]}}\n' > "$f"
c_rc=0; python3 "$HOOKS/agy-config.py" check "$f" --perms "$T/agy-none.json" >/dev/null 2>&1 || c_rc=$?
printf '{"permissions": {}}\n' > "$T/agy-auto.json"
a_rc=0; python3 "$HOOKS/agy-config.py" check "$T/agy-auto.json" --perms "$T/agy-none.json" >"$T/agy.check" 2>&1 || a_rc=$?
if [ "$c_rc" -eq 0 ] && [ "$a_rc" -eq 1 ] && grep -q '^MODEMISS	antigravity-agentMode	"auto"' "$T/agy.check"; then
  pass "antigravity: a key the CLI left out counts as its default (request-review passes, the auto mode does not)"
else
  fail "antigravity: a missing key was not read as the CLI default (check $c_rc, auto $a_rc)"
fi
f="$T/agy-new/settings.json"
rc=0; python3 "$HOOKS/agy-config.py" apply "$f" --perms "$T/agy-on.json" >/dev/null 2>&1 || rc=$?
if [ "$rc" -eq 0 ] && [ "$(stat -c %a "$f" 2>/dev/null)" = 600 ] && [ "$(agy_get "$f" 'd["toolPermission"]')" = '"always-proceed"' ]; then
  pass "antigravity: a settings.json that does not exist yet is created private (0600)"
else
  fail "antigravity: a new settings.json was not created, or is readable by others (exit $rc)"
fi
f="$T/agy-broken.json"
printf '{"permissions": \n' > "$f"
cp "$f" "$T/agy-broken.before"
rc=0; python3 "$HOOKS/agy-config.py" apply "$f" --perms "$T/agy-on.json" >/dev/null 2>"$T/err" || rc=$?
p_rc=0; python3 "$HOOKS/agy-config.py" parse "$f" >/dev/null 2>&1 || p_rc=$?
if [ "$rc" -eq 1 ] && [ "$p_rc" -eq 1 ] && cmp -s "$f" "$T/agy-broken.before" && grep -q 'not valid JSON' "$T/err"; then
  pass "antigravity: a settings.json that does not parse is left alone (exit 1), and parse says so first"
else
  fail "antigravity: a settings.json that does not parse was rewritten (apply $rc, parse $p_rc)"
fi

# The rules manifest: one entry for the canonical file, and nobody else's entry is touched.
canon="$T/brain/AGENTS.md"; mkdir -p "$T/brain"; : > "$canon"
f="$T/agy-man/rules.json"
rc=0; python3 "$HOOKS/agy-config.py" manifest-apply "$f" --canon "$canon" >/dev/null 2>&1 || rc=$?
c_rc=0; python3 "$HOOKS/agy-config.py" manifest-check "$f" --canon "$canon" >/dev/null 2>&1 || c_rc=$?
if [ "$rc" -eq 0 ] && [ "$c_rc" -eq 0 ] && [ "$(agy_get "$f" 'd["entries"]')" = "[{\"path\": \"$canon\"}]" ]; then
  pass "antigravity manifest: a missing rules.json is created with one entry for the canonical file"
else
  fail "antigravity manifest: the entry for the canonical file was not written (apply $rc, check $c_rc)"
fi
printf '{"exclude": ["draft.md"], "entries": [{"path": "/mine/a.md"}, {"path": "%s", "exclude": ["x"]}, {"path": "%s"}]}\n' "$canon" "$canon" > "$f"
c_rc=0; python3 "$HOOKS/agy-config.py" manifest-check "$f" --canon "$canon" >/dev/null 2>&1 || c_rc=$?
rc=0; python3 "$HOOKS/agy-config.py" manifest-apply "$f" --canon "$canon" >/dev/null 2>&1 || rc=$?
cp "$f" "$T/agy-man.before"
rc2=0; python3 "$HOOKS/agy-config.py" manifest-apply "$f" --canon "$canon" >/dev/null 2>&1 || rc2=$?
if [ "$c_rc" -eq 1 ] && [ "$rc" -eq 0 ] && [ "$rc2" -eq 0 ] && cmp -s "$f" "$T/agy-man.before" \
   && [ "$(agy_get "$f" '[d["exclude"], d["entries"]]')" = "[[\"draft.md\"], [{\"path\": \"/mine/a.md\"}, {\"path\": \"$canon\"}]]" ]; then
  pass "antigravity manifest: a doubled entry becomes one, other entries and keys stay, and a second apply changes nothing"
else
  fail "antigravity manifest: a doubled entry survived, or another entry was lost (check $c_rc, apply $rc, again $rc2)"
fi
rc=0; python3 "$HOOKS/agy-config.py" manifest-remove "$f" --canon "$canon" >/dev/null 2>&1 || rc=$?
if [ "$rc" -eq 0 ] && [ "$(agy_get "$f" 'd["entries"]')" = '[{"path": "/mine/a.md"}]' ]; then
  pass "antigravity manifest: remove takes out the canonical entry and keeps the others"
else
  fail "antigravity manifest: remove left the canonical entry, or took another one (exit $rc)"
fi
printf '{"entries": [{"path": "%s"}]}\n' "$canon" > "$f"
rc=0; python3 "$HOOKS/agy-config.py" manifest-remove "$f" --canon "$canon" >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 0 ] && [ ! -e "$f" ] && pass "antigravity manifest: a manifest that held only our entry is deleted on remove" \
  || fail "antigravity manifest: an empty manifest was left behind (exit $rc)"
printf '{"entries": \n' > "$f"; cp "$f" "$T/agy-man.broken"
rc=0; python3 "$HOOKS/agy-config.py" manifest-apply "$f" --canon "$canon" >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 1 ] && cmp -s "$f" "$T/agy-man.broken" && pass "antigravity manifest: a rules.json that does not parse is left alone (exit 1)" \
  || fail "antigravity manifest: a rules.json that does not parse was rewritten (exit $rc)"

# --- local-rules.py -------------------------------------------------------------
lr_home() {
  local h
  h="$(mktemp -d -p "$T")"
  mkdir -p "$h/.agents" "$h/.config/opencode" "$h/backup"
  printf '%s\n' "$h"
}
h="$(lr_home)"
printf '{ "caveman": "off" \n' > "$h/.agents/local.json"
rc=0; python3 "$HOOKS/local-rules.py" apply --home "$h" >/dev/null 2>"$T/err" || rc=$?
if [ "$rc" -eq 2 ] && grep -q 'local.json' "$T/err" && [ ! -e "$h/.claude/rules/1config-local.md" ]; then
  pass "local.json that is not valid JSON stops with exit 2, and no rule is written"
else
  fail "a broken local.json was read as 'no override' (exit $rc)"
fi
h="$(lr_home)"
printf '{ "caveman": "of" }\n' > "$h/.agents/local.json"
rc=0; python3 "$HOOKS/local-rules.py" apply --home "$h" >/dev/null 2>"$T/err" || rc=$?
if [ "$rc" -eq 2 ] && grep -q 'caveman' "$T/err"; then
  pass "a caveman level that is not off, lite, full, or ultra stops with exit 2"
else
  fail "a misspelled caveman level was read as 'full' (exit $rc)"
fi
h="$(lr_home)"
printf '{ "caveman": "full" }\n' > "$h/.agents/local.json"
rc=0; python3 "$HOOKS/local-rules.py" apply --home "$h" >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 0 ] && pass "caveman full, the default, is accepted" || fail "caveman full was refused (exit $rc)"
# Antigravity drops a file under rules/ that has no valid trigger, and says nothing.
h="$(lr_home)"
printf '{ "caveman": "lite" }\n' > "$h/.agents/local.json"
rc=0; python3 "$HOOKS/local-rules.py" apply --home "$h" >/dev/null 2>&1 || rc=$?
if [ "$rc" -eq 0 ] && [ "$(sed -n '1,2p' "$h/.gemini/config/rules/1config-local.md" 2>/dev/null)" = $'---\ntrigger: always_on' ] \
   && grep -q 'Caveman level on this machine: \*\*lite\*\*' "$h/.gemini/config/rules/1config-local.md"; then
  pass "the Antigravity local rule starts with trigger: always_on"
else
  fail "the Antigravity local rule is missing, or has no always_on trigger (exit $rc)"
fi

# The rewrite of opencode.jsonc drops comments. The file as it was goes to the backup first.
h="$(lr_home)"
printf '{ "caveman": "lite" }\n' > "$h/.agents/local.json"
printf '{\n  // my own comment\n  "model": "x"\n}\n' > "$h/.config/opencode/opencode.jsonc"
rc=0; python3 "$HOOKS/local-rules.py" apply --home "$h" --backup-dir "$h/backup" >/dev/null 2>&1 || rc=$?
if [ "$rc" -eq 0 ] && grep -q '1config-local.md' "$h/.config/opencode/opencode.jsonc" \
   && grep -q 'my own comment' "$h/backup/opencode-local-rules.jsonc" 2>/dev/null; then
  pass "opencode.jsonc is saved to the backup before local-rules rewrites it"
else
  fail "opencode.jsonc was rewritten with no saved copy (exit $rc)"
fi

# --- the preflight asks before setup writes -------------------------------------
h="$(mktemp -d -p "$T")"
mkdir -p "$h/.grok"
printf '[permission]\nallow = []\nmy_own_key = true\n' > "$h/.grok/config.toml"
cp "$h/.grok/config.toml" "$T/pf.before"
rc=0; HOME="$h" bash "$HOOKS/preflight.sh" >"$T/pf.out" 2>&1 || rc=$?
if [ "$rc" -eq 1 ] && grep -q 'cannot edit ~/.grok/config.toml' "$T/pf.out" && grep -q 'my_own_key' "$T/pf.out" \
   && cmp -s "$h/.grok/config.toml" "$T/pf.before"; then
  pass "preflight stops on a Grok config that setup would stop on midway, and writes nothing"
else
  fail "preflight did not name a Grok config that stops setup midway (exit $rc)"
fi

# --- platform.sh: the package family, and the install line that goes with it ----
# shellcheck disable=SC1091
. "$HOOKS/platform.sh"
plat_case() {
  local label="$1" body="$2" has_omarchy="$3" want_family="$4" want_hint="$5" f="$T/os-release"
  printf '%s' "$body" > "$f"
  platform_detect "$f" "$has_omarchy"
  if [ "$FAMILY" = "$want_family" ] && printf '%s\n' "$HINT" | has -F -- "$want_hint"; then
    pass "$label"
  else
    fail "$label (family $FAMILY, hint: $HINT)"
  fi
}
plat_case "platform: Ubuntu is the debian family and gets the apt line" \
  $'NAME="Ubuntu"\nID=ubuntu\nID_LIKE=debian\n' 0 debian 'apt-get install'
plat_case "platform: a Debian derivative is found through ID_LIKE" \
  $'ID=pop\nID_LIKE="ubuntu debian"\n' 0 debian 'texlive-full'
plat_case "platform: Arch gets the pacman line" $'ID=arch\n' 0 arch 'pacman -S'
plat_case "platform: Omarchy wins over the os-release file" $'ID=arch\n' 1 omarchy 'omarchy pkg add'
plat_case "platform: an unknown system gets the plain list, not another system's command" \
  $'ID=fedora\n' 0 unknown 'install python3'

# A gpg.program that names a file which is not there: git cannot sign or check
# anything, and its own error does not say why. The preflight names the fix.
h="$(mktemp -d -p "$T")"
printf '[gpg]\n\tprogram = %s/no-such-wrapper.sh\n' "$h" > "$h/gitconfig"
rc=0; HOME="$h" GIT_CONFIG_GLOBAL="$h/gitconfig" bash "$HOOKS/preflight.sh" >"$T/pf2.out" 2>&1 || rc=$?
if [ "$rc" -eq 1 ] && grep -q "gpg.program is '$h/no-such-wrapper.sh'" "$T/pf2.out" \
   && grep -q 'unset gpg.program' "$T/pf2.out"; then
  pass "preflight names a gpg.program that points at a program which does not exist"
else
  fail "preflight did not name a gpg.program that points nowhere (exit $rc)"
fi

[ "$fails" -eq 0 ]
