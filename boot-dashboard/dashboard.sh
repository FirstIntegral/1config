#!/usr/bin/env bash
# boot-dashboard — slick one-screen summary of boot checks / tool status.
# Source lives under ~/.agents; opened on login via autostart + launch.sh.
set -u

AGENTS_HOME="${AGENTS_HOME:-$HOME/.agents}"

# Autostart does not inherit the login shell's PATH. hooks/tool-path.sh puts it
# first, so a mise-managed CLI resolves here the way it does in a terminal.
if [ -f "$AGENTS_HOME/hooks/tool-path.sh" ]; then
  # shellcheck disable=SC1091
  . "$AGENTS_HOME/hooks/tool-path.sh"
  PATH="$(agents_tool_path)"
else
  PATH="$HOME/.opencode/bin:$HOME/.grok/bin:$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin"
fi
export PATH
GUARD_DIR="$HOME/cron-jobs/agents-symlink-guard"
MEM_DIR="$HOME/cron-jobs/claude-memory-guard"
UPD_DIR="$HOME/cron-jobs/ai-terminal-tools-update-on-boot"
UPD_LOG="$UPD_DIR/update-apps.log"
UPD_LOCK="$UPD_DIR/.update.lock"

# ── colors (plain if not a tty) ────────────────────────────────────────────
if [ -t 1 ] && [ "${NO_COLOR:-}" = "" ]; then
  R=$'\033[0m'
  DIM=$'\033[2m'
  BOLD=$'\033[1m'
  GREEN=$'\033[32m'
  RED=$'\033[31m'
  YELLOW=$'\033[33m'
  CYAN=$'\033[36m'
  BLUE=$'\033[34m'
  GRAY=$'\033[90m'
else
  R=; DIM=; BOLD=; GREEN=; RED=; YELLOW=; CYAN=; BLUE=; GRAY=
fi

pass=0
fail=0
warn=0
# Warn/fail lines kept for close-slip.txt. Empty means CLEAN.
slip_lines=()
# Filled by check_brain_sync. 99 = the hook never ran. Setup runs only when
# brain_sync_needs_setup says this boot fast-forwarded.
brain_sync_rc=99
brain_sync_out=""

# ── layout helpers ─────────────────────────────────────────────────────────
clear_screen() { printf '\033[2J\033[H'; }

line() {
  printf "  ${GRAY}%s${R}\n" "────────────────────────────────────────────────"
}

header() {
  local host now
  host="$(hostname 2>/dev/null || echo host)"
  now="$(date '+%Y-%m-%d  %H:%M')"
  printf "\n"
  printf "  ${BOLD}${CYAN}agents${R}  ${DIM}boot status${R}\n"
  printf "  ${GRAY}%s · %s${R}\n" "$host" "$now"
  line
}

slip_note() {
  # Keep warn/fail text for the close slip. Tool updates already have a log.
  local st="$1" label="$2" detail="$3"
  case "$st" in
    warn|fail) ;;
    *) return 0 ;;
  esac
  [ "$label" = "tool updates" ] && return 0
  detail="${detail//$'\n'/ }"
  detail="${detail//$'\r'/ }"
  slip_lines+=("$st  $label  $detail")
}

row() {
  # row STATUS LABEL DETAIL
  local st="$1" label="$2" detail="$3"
  local icon color
  case "$st" in
    ok)   icon="✓"; color="$GREEN";  pass=$((pass + 1)) ;;
    fail) icon="✗"; color="$RED";    fail=$((fail + 1)) ;;
    warn) icon="!"; color="$YELLOW"; warn=$((warn + 1)) ;;
    run)  icon="…"; color="$BLUE" ;;
    skip) icon="–"; color="$GRAY" ;;
    *)    icon="·"; color="$GRAY" ;;
  esac
  printf "  ${color}%s${R}  ${BOLD}%-18s${R}  ${DIM}%s${R}\n" "$icon" "$label" "$detail"
  slip_note "$st" "$label" "$detail"
}

note() {
  # note TEXT — dim sub-line under the preceding row. Not a row, not in the slip.
  printf "     ${DIM}%s${R}\n" "$1"
}

spinner_wait() {
  # spinner_wait SECONDS message — brief visual wait
  local total="$1" msg="$2" i=0
  local frames=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
  local end=$((SECONDS + total))
  while [ "$SECONDS" -lt "$end" ]; do
    printf "\r  ${BLUE}%s${R}  ${DIM}%s${R}   " "${frames[$((i % ${#frames[@]}))]}" "$msg"
    sleep 0.1
    i=$((i + 1))
  done
  printf "\r\033[K"
}

# ── checks ─────────────────────────────────────────────────────────────────
# Light probe: HEAD + small endpoint. Full github.com HTML is huge and often
# trips short curl timeouts even when the net is fine (boot race + slow path).
net_probe() {
  curl -fsS --max-time 8 -o /dev/null -I https://github.com 2>/dev/null \
    || curl -fsS --max-time 8 -o /dev/null https://api.github.com 2>/dev/null
}

check_network() {
  # Boot often fires before DHCP/WiFi is ready — retry briefly instead of
  # false "github slow" on first miss.
  local attempts="${BOOT_DASHBOARD_NET_ATTEMPTS:-6}"
  local gap="${BOOT_DASHBOARD_NET_GAP:-3}"
  local i=1
  local frames=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
  local fi=0

  while [ "$i" -le "$attempts" ]; do
    if net_probe; then
      printf "\r\033[K"
      if [ "$i" -eq 1 ]; then
        row ok "network" "github reachable"
      else
        row ok "network" "github reachable (attempt $i/${attempts})"
      fi
      return 0
    fi
    if [ "$i" -lt "$attempts" ]; then
      printf "\r  ${BLUE}%s${R}  ${BOLD}%-18s${R}  ${DIM}waiting for net (%s/%s)…${R}   " \
        "${frames[$((fi % ${#frames[@]}))]}" "network" "$i" "$attempts"
      sleep "$gap"
      fi=$((fi + 1))
    fi
    i=$((i + 1))
  done
  printf "\r\033[K"

  if ping -c1 -W2 1.1.1.1 >/dev/null 2>&1 \
    || ping -c1 -W2 8.8.8.8 >/dev/null 2>&1; then
    row warn "network" "online, github slow/unreachable"
    return 1
  fi
  row fail "network" "offline"
  return 1
}

check_symlinks() {
  local okc=0 f
  for f in "$HOME/.grok/AGENTS.md" "$HOME/.config/opencode/AGENTS.md" "$HOME/.claude/CLAUDE.md" "$HOME/.cursor/AGENTS.md"; do
    if [ -L "$f" ] && [ "$(readlink -f "$f" 2>/dev/null)" = "$AGENTS_HOME/AGENTS.md" ]; then
      okc=$((okc + 1))
    fi
  done
  if [ "$okc" -eq 4 ]; then
    row ok "symlinks" "4/4 → ~/.agents/AGENTS.md"
    return 0
  fi
  row fail "symlinks" "$okc/4 ok — run setup.sh"
  return 1
}

check_link_guard() {
  if [ ! -x "$GUARD_DIR/check-links.sh" ]; then
    row fail "link guard" "missing"
    return 1
  fi
  # `rc=$?` after an `if ...; fi` is always 0, so the code is taken here.
  local rc=0
  "$GUARD_DIR/check-links.sh" >/dev/null 2>&1 || rc=$?
  if [ "$rc" -eq 0 ]; then
    row ok "link guard" "healthy"
    return 0
  fi
  if [ -f "$GUARD_DIR/NEEDS-SYMLINK-MERGE" ]; then
    row warn "link guard" "a stray rules file waits for you: $(head -n 1 "$GUARD_DIR/NEEDS-SYMLINK-MERGE") — read it, merge by hand, delete it"
    return 1
  fi
  row warn "link guard" "exit $rc (see check-links.log)"
  return 1
}

check_mem_guard() {
  if [ ! -x "$MEM_DIR/check-memory.sh" ]; then
    row fail "memory guard" "missing"
    return 1
  fi
  if "$MEM_DIR/check-memory.sh" >/dev/null 2>&1; then
    row ok "memory guard" "clean"
    return 0
  fi
  if [ -f "$MEM_DIR/NEEDS-MEMORY-MERGE" ]; then
    row warn "memory guard" "NEEDS-MEMORY-MERGE — residue to merge"
    return 1
  fi
  row warn "memory guard" "exit non-zero (see check-memory.log)"
  return 1
}

check_verify() {
  if [ ! -x "$AGENTS_HOME/verify.sh" ]; then
    row fail "verify" "verify.sh missing"
    return 1
  fi
  local out rc nfail last
  rc=0
  out="$(bash "$AGENTS_HOME/verify.sh" 2>&1)" || rc=$?
  if echo "$out" | grep -q '== PASS'; then
    row ok "ecosystem" "verify PASS"
    return 0
  fi
  # Count real check failures only ("  FAIL  ..."), not the "== FAIL ==" summary line.
  # Zero of those, and no PASS, means the script died (set -e) before bad().
  # Reporting that as "verify FAIL (0)" hid the dead command.
  nfail="$(echo "$out" | grep -cE '^  FAIL  ' || true)"
  if [ "$nfail" -eq 0 ]; then
    last="$(printf '%s\n' "$out" | sed '/^$/d' | tail -1)"
    last="${last#"${last%%[![:space:]]*}"}"
    if [ "${#last}" -gt 90 ]; then
      last="${last:0:87}..."
    fi
    if [ -n "$last" ]; then
      row fail "ecosystem" "verify aborted (exit $rc) — $last"
    else
      row fail "ecosystem" "verify aborted (exit $rc) — no FAIL lines"
    fi
    return 1
  fi
  row fail "ecosystem" "verify FAIL ($nfail) — bash ~/.agents/verify.sh"
  return 1
}

tool_version() {
  # First dotted number the tool prints, or "?". The pipeline's own status is
  # head's, so an `|| echo '?'` after it never fired and a missing CLI printed blank.
  local v
  v="$("$1" --version 2>/dev/null | head -1 | grep -oE '[0-9]+(\.[0-9]+)+' | head -1)"
  printf '%s\n' "${v:-?}"
}

check_versions() {
  local g c o u a
  g="$(tool_version grok)"
  c="$(tool_version claude)"
  o="$(tool_version opencode)"
  u="$(tool_version cursor-agent)"
  a="$(tool_version agy)"
  if [ "$g" != "?" ] || [ "$c" != "?" ] || [ "$o" != "?" ] || [ "$u" != "?" ] || [ "$a" != "?" ]; then
    row ok "tool versions" "grok $g · claude $c · opencode $o · cursor $u · agy $a"
  else
    row warn "tool versions" "CLIs not on PATH yet"
  fi
}

check_gpg_sign() {
  # One test signature with pinentry off: does a commit sign with nobody at the keyboard?
  local chk="$AGENTS_HOME/hooks/gpg-sign-check.sh" rc=0
  if [ ! -f "$chk" ]; then
    row warn "signing" "hooks/gpg-sign-check.sh missing"
    return 1
  fi
  bash "$chk" >/dev/null 2>&1 || rc=$?
  case "$rc" in
    0)
      row ok "signing" "commits sign with no prompt"
      return 0
      ;;
    1)
      row warn "signing" "the key needs its passphrase — gpg will ask at the next commit"
      ;;
    *)
      row warn "signing" "no signing key on this machine — git config --global user.signingkey"
      ;;
  esac
  return 1
}

updater_running() {
  # lock held OR boot-check/update process alive
  if pgrep -f 'ai-terminal-tools-update-on-boot/(boot-check|update-apps)\.sh' >/dev/null 2>&1; then
    return 0
  fi
  if [ -f "$UPD_LOCK" ] && command -v fuser >/dev/null 2>&1; then
    fuser "$UPD_LOCK" >/dev/null 2>&1 && return 0
  fi
  return 1
}

check_tool_updates() {
  # Observe boot updater; wait a bit if still running (does not start a new upgrade).
  # One in-place status line only (no permanent "run" row that doubles with final).
  local max_wait="${BOOT_DASHBOARD_UPD_WAIT:-180}"  # 3 min default; UI must not hang forever
  local waited=0
  if updater_running; then
    while updater_running && [ "$waited" -lt "$max_wait" ]; do
      printf "\r  ${BLUE}…${R}  ${BOLD}%-18s${R}  ${DIM}still updating (%ss / ${max_wait}s)${R}   " \
        "tool updates" "$waited"
      sleep 2
      waited=$((waited + 2))
    done
    printf "\r\033[2K"
  fi

  if updater_running; then
    # Background cron still working (each tool has 300s timeout). Fine to close UI.
    row warn "tool updates" "still running after ${max_wait}s — background OK · $UPD_LOG"
    return 1
  fi

  if [ ! -f "$UPD_LOG" ]; then
    row warn "tool updates" "no log yet (first boot?)"
    return 1
  fi

  local last endline
  last="$(tail -40 "$UPD_LOG" 2>/dev/null || true)"
  endline="$(echo "$last" | grep 'update-apps run END' | tail -1 || true)"
  if echo "$last" | grep -q 'no net after all retries'; then
    row warn "tool updates" "skipped — no network at boot"
    return 1
  fi
  if echo "$endline" | grep -q 'fail=0'; then
    local when
    when="$(echo "$endline" | grep -oE '[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:]+' | head -1 || echo recent)"
    row ok "tool updates" "ok · $when"
    return 0
  fi
  if echo "$endline" | grep -q 'fail=1'; then
    # One tool timed out / failed; others may still be OK — warn not hard fail
    local hint
    hint="$(echo "$last" | grep -E 'TIMED OUT|FAILED' | tail -1 | sed 's/.*] //' || true)"
    if [ -n "$hint" ]; then
      row warn "tool updates" "$hint · see log"
    else
      row warn "tool updates" "partial fail — see $UPD_LOG"
    fi
    return 1
  fi
  # No END yet but not running — mid-log or stale
  if echo "$last" | grep -q 'update-apps run START'; then
    row warn "tool updates" "log incomplete (interrupted?)"
    return 1
  fi
  row warn "tool updates" "no completed run in log"
  return 1
}

# True only for the hook's own fast-forward line on exit 0. "up to date" is
# also exit 0 and must not install. Ahead, dirty, and diverged must not either.
# Do not call sync.sh from here. That script publishes.
brain_sync_needs_setup() {
  local rc="$1" msg="$2" line
  [ "$rc" -eq 0 ] || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      "fast-forwarded "*) return 0 ;;
    esac
  done <<<"$msg"
  return 1
}

check_brain_sync() {
  # Fetch origin/main and, if the local checkout is behind the remote in BRAIN_REMOTE,
  # fast-forward to match. Safe: ff-only, allowlisted remote, never over local edits.
  local hook="$AGENTS_HOME/hooks/brain-sync.sh"
  if [ ! -x "$hook" ]; then
    brain_sync_rc=99
    brain_sync_out="hook missing"
    row warn "brain sync" "hook missing — run setup.sh"
    return 1
  fi
  local out rc
  # No `|| true`: this script is `set -u` only, and `|| true` forces $? to 0,
  # which painted a green row for every sync failure.
  out="$("$hook" 2>&1)"
  rc=$?
  brain_sync_rc=$rc
  brain_sync_out=$out
  case "$rc" in
    0) row ok "brain sync" "$out" ;;
    1) row warn "brain sync" "fetch failed — offline or key not loaded" ;;
    2) row warn "brain sync" "local ahead — unpushed commits" ;;
    3) row warn "brain sync" "behind + local edits — manual merge" ;;
    4) row fail "brain sync" "$out" ;;
    5) row warn "brain sync" "$out"
       note "review, then: git -C ~/.agents merge --ff-only origin/main && bash ~/.agents/setup.sh" ;;
    6) row fail "brain sync" "$out"
       note "an unsigned push to origin is not installed. Inspect: git -C ~/.agents log main..origin/main" ;;
    7) row warn "brain sync" "$out"
       note "a person takes this, not an agent: run '1config pull' in a terminal, read the diff, type: change trust. Then: bash ~/.agents/setup.sh" ;;
    *) row warn "brain sync" "$out" ;;
  esac
}

check_notes_clone() {
  # Every login. A fast-forward boot also clones from setup.sh; this row
  # covers a machine that is already current and still has no clone.
  # Failure is a warn. The next login retries. Never creates the GitHub repo.
  local hook home clone out rc hint
  hook="$AGENTS_HOME/hooks/notes-sync.sh"
  home="$(getent passwd "$(id -un)" | awk -F: '{print $6; exit}')"
  clone="$home/.local/share/machine-notes"
  if [ ! -x "$hook" ]; then
    row warn "machine notes" "hook missing"
    return 1
  fi
  if [ -e "$clone/.git" ]; then
    row ok "machine notes" "cloned"
    return 0
  fi
  printf "  ${BLUE}…${R}  ${BOLD}%-18s${R}  ${DIM}%s${R}" \
    "machine notes" "cloning…"
  rc=0
  out="$(env -u NOTES_SYNC_HOME -u NOTES_SYNC_TEST_ROOT -u NOTES_REMOTE_FILE bash "$hook" setup 2>&1)" || rc=$?
  printf "\r\033[2K"
  if [ "$rc" -eq 0 ] && [ -e "$clone/.git" ]; then
    row ok "machine notes" "cloned"
    return 0
  fi
  # No URL in NOTES_REMOTE: the owner of this checkout has no notes repo. Not a warn.
  if [ "$rc" -eq 0 ] && printf '%s\n' "$out" | grep -qx 'notes: off'; then
    row skip "machine notes" "off (NOTES_REMOTE has no URL)"
    return 0
  fi
  hint="$(printf '%s\n' "$out" | tail -1)"
  hint="${hint#"${hint%%[![:space:]]*}"}"
  if [ "${#hint}" -gt 70 ]; then
    hint="${hint:0:67}..."
  fi
  if [ -n "$hint" ]; then
    row warn "machine notes" "clone failed — $hint"
  else
    row warn "machine notes" "clone failed — offline or key not loaded"
  fi
  return 1
}

check_setup_after_ff() {
  # Install the tree this boot just fast-forwarded. Runs after the tool
  # updater so both writers of inventory.local.md are finished before verify.
  # setup.sh already ends in verify.sh; the ecosystem row still runs verify
  # so a pull day and a quiet day share that line.
  brain_sync_needs_setup "$brain_sync_rc" "$brain_sync_out" || return 0
  local setup out rc hint
  setup="$AGENTS_HOME/setup.sh"
  if [ ! -x "$setup" ]; then
    row fail "setup" "setup.sh missing after fast-forward"
    return 1
  fi
  printf "  ${BLUE}…${R}  ${BOLD}%-18s${R}  ${DIM}%s${R}" \
    "setup" "installing fast-forward…"
  out="$(bash "$setup" 2>&1)"
  rc=$?
  printf "\r\033[2K"
  if [ "$rc" -eq 0 ]; then
    row ok "setup" "installed after fast-forward"
    return 0
  fi
  hint="$(printf '%s\n' "$out" | grep -E 'ERROR:|== FAIL' | tail -1 || true)"
  hint="${hint#"${hint%%[![:space:]]*}"}"
  if [ "${#hint}" -gt 90 ]; then
    hint="${hint:0:87}..."
  fi
  if [ -n "$hint" ]; then
    row fail "setup" "exit $rc — $hint"
  else
    row fail "setup" "setup.sh exit $rc after fast-forward"
  fi
  return 1
}

# dots_gate DIR — fetch the pack's origin/main and check what it brings against
# the signer list. The reason is left in DOTS_GATE_WHY.
#   0  nothing new, or every new commit is signed by a listed key
#   1  the fetch failed. The caller must not run the pack's sync: that script
#      would fetch by itself, and what it got would be applied unchecked
#   5  the new commits were made on github.com (web-flow)
#   6  a new commit is unsigned or signed by an unlisted key, or the gate is missing
DOTS_GATE_WHY=""
dots_gate() {
  local dots="$1" gate="$AGENTS_HOME/hooks/verify-incoming.sh" base tip rc=0
  DOTS_GATE_WHY=""
  git -C "$dots" rev-parse --git-dir >/dev/null 2>&1 || return 0
  if [ ! -f "$gate" ]; then
    DOTS_GATE_WHY="hooks/verify-incoming.sh is missing"
    return 6
  fi
  if ! GIT_SSH_COMMAND="ssh -o BatchMode=yes -o ConnectTimeout=10" timeout 45 \
       git -C "$dots" fetch -q --no-tags origin "+refs/heads/main:refs/remotes/origin/main" 2>/dev/null; then
    DOTS_GATE_WHY="fetch failed"
    return 1
  fi
  base="$(git -C "$dots" rev-parse -q --verify refs/heads/main 2>/dev/null || true)"
  tip="$(git -C "$dots" rev-parse -q --verify refs/remotes/origin/main 2>/dev/null || true)"
  if [ -z "$base" ] || [ -z "$tip" ] || [ "$base" = "$tip" ]; then
    return 0
  fi
  # A diverged pack is the sync script's own exit 5. Only a fast-forward is taken.
  git -C "$dots" merge-base --is-ancestor "$base" "$tip" 2>/dev/null || return 0
  DOTS_GATE_WHY="$(bash "$gate" "$dots" "$base" "$tip" 2>&1)" || rc=$?
  case "$rc" in
    0|5) return "$rc" ;;
    *) return 6 ;;
  esac
}

check_dots_sync() {
  # Omarchy config pack (github:FirstIntegral/omarchy-dots) — fetch, ff-only pull,
  # drift-check ~/.config, auto-apply on drift. Skips cleanly on non-Omarchy boxes
  # or when the pack is not cloned here. Exit 5 renders the diverged live files
  # and both ways out instead of sync.sh's bare "resolve by hand:" line.
  local dots="$HOME/Projects/omarchy-dots"
  local script="$dots/sync.sh"
  if ! command -v omarchy >/dev/null 2>&1; then
    row skip "omarchy dots" "not an Omarchy machine"
    return 0
  fi
  if [ ! -x "$script" ]; then
    row warn "omarchy dots" "no sync.sh — clone omarchy-dots to ~/Projects/omarchy-dots"
    return 1
  fi
  # sync.sh applies the pack to ~/.config the moment it is pulled, so the pull
  # waits on the same signature gate as the brain. dots_gate fetches and checks;
  # sync.sh then works from the ref it fetched and does not fetch again.
  local grc=0
  dots_gate "$dots" || grc=$?
  case "$grc" in
    0) ;;
    1) row warn "omarchy dots" "fetch failed — offline or key not loaded"
       return 1 ;;
    5) row warn "omarchy dots" "not pulled — $DOTS_GATE_WHY"
       note "review, then: git -C ~/Projects/omarchy-dots merge --ff-only origin/main && bash ~/Projects/omarchy-dots/sync.sh"
       return 1 ;;
    *) row fail "omarchy dots" "NOT pulled — $DOTS_GATE_WHY"
       return 1 ;;
  esac
  local out rc last
  out="$(DOTS_SYNC_SKIP_FETCH=1 bash "$script" 2>&1)"
  rc=$?
  last="$(echo "$out" | grep -E '^dots-sync:' | tail -1 | sed 's/^dots-sync: //')"
  [ -n "$last" ] || last="$(echo "$out" | tail -1)"
  case "$rc" in
    0) row ok "omarchy dots" "$last" ;;
    1) row warn "omarchy dots" "fetch failed — offline or key not loaded" ;;
    2) row warn "omarchy dots" "$last"
       note "unpushed commits in ~/Projects/omarchy-dots — push or reset, then re-sync" ;;
    3) row warn "omarchy dots" "$last"
       note "uncommitted changes in ~/Projects/omarchy-dots — commit or stash, then re-sync" ;;
    5)
      # Live files diverge from the pack: edited locally, or moved on both
      # sides. sync.sh never clobbers them and applies nothing (apply.sh
      # installs the whole pack, so a mixed apply would take the edits with
      # it). The row only had room for "resolve by hand:" — list the files
      # and the two resolutions under it.
      local files nfiles also short
      files="$(echo "$out" | grep -E '^  - .*\((local edit|changed on both sides)\)' \
        | sed "s|^  - $HOME/|~/|; s|^  - ||")"
      nfiles="$(printf '%s\n' "$files" | grep -c .)"
      if [ "$nfiles" -eq 0 ]; then
        row warn "omarchy dots" "$last"
        return 1
      fi
      # Name the first file in the row itself: this text is what the close
      # slip and the plugin's Boot slip detail show, so "resolve by hand"
      # carries the path. Shorter only if the file lies under ~/.config.
      short="$(printf '%s\n' "$files" | head -1 | sed 's/ (.*//; s|^~/\.config/||')"
      if [ "$nfiles" -eq 1 ]; then
        row warn "omarchy dots" "1 edited: $short — not applied"
      else
        row warn "omarchy dots" "$nfiles edited: $short +$((nfiles - 1)) — not applied"
      fi
      printf '%s\n' "$files" | head -3 | while IFS= read -r f; do note "$f"; done
      [ "$nfiles" -gt 3 ] && note "+ $((nfiles - 3)) more — bash ~/Projects/omarchy-dots/sync.sh"
      also="$(echo "$out" | grep -E '^  \([0-9]+ missing / [0-9]+ incoming also waiting')"
      [ -n "$also" ] && note "${also#  }"
      note "keep: copy the live files into ~/Projects/omarchy-dots, commit, push"
      note "force: bash ~/Projects/omarchy-dots/apply.sh (overwrites the local edits)"
      ;;
    *) row fail "omarchy dots" "$last" ;;
  esac
}

write_close_slip() {
  # Overwrite close-slip.txt. CLEAN if this run had no kept warn/fail.
  # A missing file means the dashboard has not exited since the slip existed.
  local dest tmp
  dest="${BOOT_DASHBOARD_SLIP:-$AGENTS_HOME/boot-dashboard/close-slip.txt}"
  mkdir -p "$(dirname "$dest")" || return 0
  tmp="$(mktemp /tmp/close-slip.XXXXXX)" || return 0
  if [ "${#slip_lines[@]}" -eq 0 ]; then
    printf 'CLEAN\n' >"$tmp"
  else
    printf '%s\n' "${slip_lines[@]}" >"$tmp"
  fi
  mv -f "$tmp" "$dest" || rm -f "$tmp"
}

slip_selftest() {
  local dir dest want
  dir="$(mktemp -d)"
  dest="$dir/close-slip.txt"
  want="$dir/want"
  BOOT_DASHBOARD_SLIP="$dest"

  slip_lines=()
  row ok "network" "github reachable" >/dev/null
  row skip "omarchy dots" "not an Omarchy machine" >/dev/null
  row warn "tool updates" "partial fail" >/dev/null
  write_close_slip
  printf 'CLEAN\n' >"$want"
  if ! cmp -s "$want" "$dest"; then
    echo "close-slip selftest: clean case mismatch" >&2
    rm -rf "$dir"
    return 1
  fi

  slip_lines=()
  row warn "signing" "the key needs its passphrase" >/dev/null
  row fail "network" "offline" >/dev/null
  row warn "tool updates" "partial fail" >/dev/null
  row warn "brain sync" $'line one\nline two' >/dev/null
  write_close_slip
  printf '%s\n' \
    "warn  signing  the key needs its passphrase" \
    "fail  network  offline" \
    "warn  brain sync  line one line two" >"$want"
  if ! cmp -s "$want" "$dest"; then
    echo "close-slip selftest: warn/fail case mismatch" >&2
    rm -rf "$dir"
    return 1
  fi

  slip_lines=()
  row ok "network" "github reachable" >/dev/null
  write_close_slip
  printf 'CLEAN\n' >"$want"
  if ! cmp -s "$want" "$dest"; then
    echo "close-slip selftest: overwrite case mismatch" >&2
    rm -rf "$dir"
    return 1
  fi

  rm -rf "$dir"
  return 0
}

setup_gate_selftest() {
  # The predicate only. This must not run setup.sh.
  local fail=0
  brain_sync_needs_setup 0 "fast-forwarded 27 commit(s) → matches origin/main" || fail=1
  brain_sync_needs_setup 0 $'note\nfast-forwarded 1 commit(s) → matches origin/main' || fail=1
  brain_sync_needs_setup 0 "up to date" && fail=1
  brain_sync_needs_setup 0 "" && fail=1
  brain_sync_needs_setup 2 "2 local commit(s) ahead — not pulling" && fail=1
  brain_sync_needs_setup 3 "3 commit(s) behind but tree dirty — not pulling" && fail=1
  brain_sync_needs_setup 4 "diverged from origin/main (3 behind, 1 ahead) — needs a manual merge" && fail=1
  brain_sync_needs_setup 1 "brain-sync: fetch failed (offline or key not available)" && fail=1
  brain_sync_needs_setup 5 "2 behind, not pulled — abc1234 was made on github.com (web-flow signature)" && fail=1
  brain_sync_needs_setup 6 "2 behind, NOT pulled — abc1234 is unsigned" && fail=1
  brain_sync_needs_setup 7 "2 behind, not pulled — origin changes who the brain trusts (BRAIN_SIGNERS); run in a terminal: 1config pull" && fail=1
  if [ "$fail" -ne 0 ]; then
    echo "setup-gate selftest failed" >&2
    return 1
  fi
  return 0
}

# ── main ───────────────────────────────────────────────────────────────────
main() {
  # Window close is SIGHUP. Exit writes the slip once. Trap stays inside main
  # so --slip-selftest does not touch the real file.
  trap write_close_slip EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM

  # Prefer compact size if the terminal honors CSI 8 (rows;cols). launch.sh
  # also forces Ptyxis window-size for this one window.
  if [ -t 1 ]; then
    printf '\033[8;32;92t' 2>/dev/null || true
  fi

  clear_screen
  header
  printf "  ${DIM}running checks…${R}\n\n"

  # Seed the gpg-agent cache before anything slow. Tool updates and verify
  # can take minutes; a git commit in that window used to pop pinentry.
  check_gpg_sign
  check_network
  check_brain_sync
  check_dots_sync
  check_symlinks
  check_link_guard
  check_mem_guard
  # Tool updater rewrites gitignored inventory.local.md — wait for it BEFORE
  # verify so boot never false-fails on a mid-upgrade version probe.
  # A fast-forward installs after that wait: setup.sh refreshes the same
  # inventory, and verify must see the installed tree, not the pre-pull copies.
  check_tool_updates
  check_setup_after_ff
  check_notes_clone
  check_verify
  check_versions

  line
  printf "\n"
  if [ "$fail" -eq 0 ] && [ "$warn" -eq 0 ]; then
    printf "  ${GREEN}${BOLD}●  READY${R}  ${DIM}all clear — go work${R}\n"
  elif [ "$fail" -eq 0 ]; then
    printf "  ${YELLOW}${BOLD}●  READY-ish${R}  ${DIM}%s warn · fine to work, glance above${R}\n" "$warn"
  else
    printf "  ${RED}${BOLD}●  NOT READY${R}  ${DIM}%s fail · %s warn — fix, then: bash ~/.agents/setup.sh${R}\n" "$fail" "$warn"
  fi
  printf "\n"
  printf "  ${GRAY}%s ok · %s warn · %s fail${R}\n" "$pass" "$warn" "$fail"
  printf "\n"
  printf "  ${DIM}press ENTER to close…${R}\n"
  # Block for ENTER when interactive (autostart window); skip in tests.
  if [ -t 0 ]; then
    read -r _ 2>/dev/null || true
  fi
}

if [ "${1:-}" = "--slip-selftest" ]; then
  slip_selftest
  exit $?
fi
if [ "${1:-}" = "--setup-gate-selftest" ]; then
  setup_gate_selftest
  exit $?
fi
# --dots-gate DIR is for hooks/trust-test.sh: the gate alone, on a scratch pack.
if [ "${1:-}" = "--dots-gate" ]; then
  [ $# -eq 2 ] && [ -d "$2" ] || { echo "usage: dashboard.sh --dots-gate DIR" >&2; exit 2; }
  _dg_rc=0
  dots_gate "$2" || _dg_rc=$?
  [ -z "$DOTS_GATE_WHY" ] || echo "$DOTS_GATE_WHY"
  exit "$_dg_rc"
fi
# An option this script does not know must not fall through to a real run:
# a real run syncs the brain and the pack and rewrites the close slip.
if [ $# -gt 0 ]; then
  echo "dashboard.sh: unknown argument: $1" >&2
  exit 2
fi
main
