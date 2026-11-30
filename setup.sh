#!/usr/bin/env bash
# setup.sh — recreate the unified AI-terminal setup on a fresh machine.
#
# Omarchy (Arch) and Ubuntu (Debian): clone ~/.agents, then:
#   bash ~/.agents/setup.sh
# Existing machine (either distro): git pull && bash ~/.agents/setup.sh
# Idempotent. Backs up anything it replaces to ~/.agents/backups/setup-<timestamp>/.
#
#   bash ~/.agents/setup.sh --dry-run   change nothing: diff the tool configs this run would
#                                       write, and list what else it would install
#   bash ~/.agents/setup.sh --preflight change nothing: say whether this machine is ready
#                                       (signing, origin, HEAD) and what to fix if not
#
# Env: SKIP_CRON=1              skip the scheduler step (testing)
#      AGENTS_SCHEDULER=cron    force cron; =timers forces systemd user units (default: auto)
set -euo pipefail

AGENTS_HOME="${AGENTS_HOME:-$HOME/.agents}"
CANON="$AGENTS_HOME/AGENTS.md"
TS="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$AGENTS_HOME/backups/setup-$TS"
GUARD_DIR="$HOME/cron-jobs/agents-symlink-guard"
MEM_GUARD_DIR="$HOME/cron-jobs/claude-memory-guard"
MEM_GUARD_SRC="$AGENTS_HOME/hooks/check-claude-memory.sh"
UPD_DIR="$HOME/cron-jobs/ai-terminal-tools-update-on-boot"
UPD_SRC="$AGENTS_HOME/updater"
SKIP_CRON="${SKIP_CRON:-0}"
DRY=0
PREFLIGHT_ONLY=0
case "${1:-}" in
  --dry-run) DRY=1 ;;
  --preflight) PREFLIGHT_ONLY=1 ;;
  '') ;;
  -h|--help) sed -n '2,15p' "$0"; exit 0 ;;
  *) echo "setup.sh: unknown argument: $1" >&2; exit 2 ;;
esac
# Where the tool configs are written. A dry run points this at a scratch copy.
TARGET_HOME="$HOME"
live() { [ "$DRY" != 1 ]; }

log() { echo "  $*"; }
die() { echo "ERROR: $*" >&2; exit 1; }

# archive_tree SRC DEST — copy by content (a symlinked SRC is followed), then
# compare. Returns 1 when DEST does not hold the same bytes afterwards. The
# caller deletes or wipes SRC only on 0.
archive_tree() {
  local src="$1" dest="$2"
  [ ! -e "$dest" ] || return 1
  cp -aL "$src" "$dest" 2>/dev/null || return 1
  if [ -d "$src" ]; then
    diff -r "$src/" "$dest/" >/dev/null 2>&1
  else
    cmp -s "$src" "$dest"
  fi
}

echo "== unified AI setup — $(date) =="

# --- 0 platform + preflight (Omarchy/Arch and Ubuntu/Debian) ----------------
echo "[0] platform"
# shellcheck disable=SC1091
. "$AGENTS_HOME/hooks/platform.sh"
_has_omarchy=0
if command -v omarchy >/dev/null 2>&1 || [ -d /usr/share/omarchy ]; then
  _has_omarchy=1
fi
platform_detect /etc/os-release "$_has_omarchy"
ID="$PLATFORM_ID"
log "family   $FAMILY (${ID:-unknown})"

need_die=0
for cmd in python3 flock git; do
  if command -v "$cmd" >/dev/null; then
    log "ok       $cmd"
  else
    log "MISSING  $cmd"
    need_die=1
  fi
done
if command -v systemctl >/dev/null 2>&1; then
  log "ok       systemd (user units schedule the guards; cron is the fallback)"
elif command -v crontab >/dev/null; then
  log "ok       crontab"
else
  log "MISSING  a scheduler — systemd user manager, or cron (Ubuntu: apt install cron · Omarchy/Arch: pacman -S cronie)"
fi
if command -v gpg >/dev/null; then
  log "ok       gpg"
else
  log "MISSING  gpg — commit signing will fail until gnupg is installed"
fi
if command -v gnome-keyring-daemon >/dev/null; then
  log "ok       gnome-keyring"
else
  log "MISSING  gnome-keyring — signing unlock needs Secret Service"
fi
if command -v latexmk >/dev/null || command -v pdflatex >/dev/null; then
  log "ok       tex"
else
  log "MISSING  texlive (writepaper_project needs it) — $HINT"
fi
if command -v elan >/dev/null 2>&1 || [ -x "${HOME}/.elan/bin/elan" ]; then
  log "ok       elan"
else
  log "MISSING  elan (writepaper Lean kernel-check) — bash ~/.agents/hooks/install-elan.sh"
fi
if [ "$need_die" -eq 1 ]; then
  echo "ERROR: required commands missing. Install, then re-run setup.sh:" >&2
  echo "  $HINT" >&2
  exit 1
fi

[ -f "$CANON" ] || die "canonical $CANON not found — copy ~/.agents first"

# --- 0a a gpg.program that points at the retired wrapper ----------------------
# Until 2026-11-21 git's gpg.program was hooks/gpg-git.sh. That file is gone, and
# git can neither sign nor check a signature through a program that is not
# there. The preflight below asks git about HEAD's signature, so this has to be
# cleared first. It is the one write that comes before the preflight, and it
# only removes a pointer to a file this repo deleted. A dry run and --preflight
# write nothing: they hand git the plain program for the length of the check.
_stale_gpg=0
if command -v git >/dev/null \
   && [ "$(git config --global --get gpg.program 2>/dev/null || true)" = "$AGENTS_HOME/hooks/gpg-git.sh" ]; then
  _stale_gpg=1
  if live && [ "$PREFLIGHT_ONLY" != 1 ]; then
    git config --global --unset gpg.program
    _stale_gpg=0
    log "git     gpg.program unset (it pointed at the retired hooks/gpg-git.sh; git calls gpg itself)"
  else
    log "note     git's gpg.program points at the retired hooks/gpg-git.sh; a real run unsets it first"
  fi
fi

# --- 0b preflight: everything verify.sh will ask for, before anything is written ---
# The last step of this script is verify.sh. Without commit signing, a listed
# origin, and a HEAD this machine can check, it fails there, after the tool
# configs, the rules links, and the schedule are already replaced. Ask first.
echo "[0b] preflight"
_pf_rc=0
if [ "$_stale_gpg" = 1 ]; then
  GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=gpg.program GIT_CONFIG_VALUE_0=gpg \
    bash "$AGENTS_HOME/hooks/preflight.sh" || _pf_rc=$?
else
  bash "$AGENTS_HOME/hooks/preflight.sh" || _pf_rc=$?
fi
if [ "$PREFLIGHT_ONLY" = 1 ]; then
  exit "$_pf_rc"
fi
if [ "$_pf_rc" -ne 0 ]; then
  if live; then
    die "setup stopped before it changed anything. Fix the lines above, then re-run: bash $AGENTS_HOME/setup.sh"
  fi
  log "note     a real run would stop here. The dry run carries on to show the rest."
fi
[ -d "$AGENTS_HOME/project-template" ] || log "WARNING: $AGENTS_HOME/project-template missing — create_project scaffolding will have no source"
# The files the config steps rewrite. A dry run copies them and works on the copy.
CONFIG_FILES=".grok/config.toml .claude/settings.json .config/opencode/opencode.jsonc .cursor/rules/1config.mdc \
.gemini/antigravity-cli/settings.json .gemini/config/rules.json \
.claude/rules/1config-local.md .grok/rules/1config-local.md .cursor/rules/1config-local.mdc .config/opencode/1config-local.md \
.gemini/config/rules/1config-local.md"
if ! live; then
  PREVIEW="$(mktemp -d)"
  trap 'rm -rf "$PREVIEW"' EXIT
  TARGET_HOME="$PREVIEW/home"
  BACKUP_DIR="$PREVIEW/backups"
  mkdir -p "$TARGET_HOME"
  for f in $CONFIG_FILES; do
    if [ -f "$HOME/$f" ]; then
      mkdir -p "$(dirname "$TARGET_HOME/$f")"
      cp -p "$HOME/$f" "$TARGET_HOME/$f"
    fi
  done
  echo "DRY RUN — nothing on this machine is changed. The config steps run on a scratch copy."
elif [ "${AGENTS_UPDATE_LOCK_HELD:-0}" != 1 ]; then
  mkdir -p "$UPD_DIR"
  exec 8>"$UPD_DIR/.update.lock"
  flock 8
fi
export AGENTS_UPDATE_LOCK_HELD=1
mkdir -p "$BACKUP_DIR"
# A tool config that does not exist yet is recorded as absent. Without that,
# uninstall.sh --restore-configs has no saved copy to put back on a fresh
# machine, and the tool keeps the autonomy mode this run is about to write.
if live; then
  for _pair in ".claude/settings.json:claude-settings.json" ".grok/config.toml:config.toml" \
               ".config/opencode/opencode.jsonc:opencode-perms.jsonc" \
               ".gemini/antigravity-cli/settings.json:agy-settings.json"; do
    [ -e "$HOME/${_pair%%:*}" ] || : > "$BACKUP_DIR/${_pair#*:}.absent"
  done
fi

# --- 1 symlinks ------------------------------------------------------------
echo "[1] symlinks → $CANON"
# hooks/link-rules.sh does the work, so verify.sh can run it on a scratch home.
if live; then
  bash "$AGENTS_HOME/hooks/link-rules.sh" "$CANON" "$BACKUP_DIR" \
    || die "a rules file could not be backed up — nothing was linked over it; see the line above"
fi

# --- 1c Cursor user rule (alwaysApply mirror of canonical) ------------------
# Cursor Code's global mechanism is a user rule; the ~/.cursor/AGENTS.md link
# above covers its AGENTS.md discovery. This file is generated, never edited.
echo "[1c] Cursor user rule → ~/.cursor/rules/1config.mdc"
mkdir -p "$TARGET_HOME/.cursor/rules"
CURSOR_RULE="$TARGET_HOME/.cursor/rules/1config.mdc"
CURSOR_TMP="$(mktemp)"
{
  printf '%s\n' '---'
  printf '%s\n' 'description: 1config global rules (generated — edit ~/.agents/AGENTS.md)'
  printf '%s\n' 'alwaysApply: true'
  printf '%s\n' '---'
  printf '\n'
  cat "$CANON"
} > "$CURSOR_TMP"
if cmp -s "$CURSOR_TMP" "$CURSOR_RULE"; then
  log "ok       $CURSOR_RULE (matches canonical)"
else
  if [ -e "$CURSOR_RULE" ]; then
    cp -p "$CURSOR_RULE" "$BACKUP_DIR/1config.mdc.pre"
  fi
  mv "$CURSOR_TMP" "$CURSOR_RULE"
  log "wrote    $CURSOR_RULE"
fi
rm -f "$CURSOR_TMP"

# --- 1d Antigravity rules manifest (the canonical file, by its own path) -----
# Antigravity CLI has no rules link. A link at ~/.gemini/AGENTS.md is loaded as a
# second copy whenever a session starts in $HOME, where ~/.agents/ is also the
# CLI's workspace folder. One manifest entry that names the canonical file is
# one rule under one path, in every folder. hooks/agy-config.py holds the edit.
echo "[1d] Antigravity rules manifest → ~/.gemini/config/rules.json"
AGY_RULES="$TARGET_HOME/.gemini/config/rules.json"
if [ ! -f "$AGENTS_HOME/hooks/agy-config.py" ]; then
  log "WARNING: hooks/agy-config.py missing — copy ~/.agents fully; Antigravity gets no rules"
else
  [ -f "$AGY_RULES" ] && cp -p "$AGY_RULES" "$BACKUP_DIR/agy-rules.json"
  python3 "$AGENTS_HOME/hooks/agy-config.py" manifest-apply "$AGY_RULES" --canon "$CANON" \
    || die "could not write the Antigravity rules manifest $AGY_RULES (see the line above); nothing was written to it"
  if [ -f "$BACKUP_DIR/agy-rules.json" ] && cmp -s "$AGY_RULES" "$BACKUP_DIR/agy-rules.json"; then
    rm -f "$BACKUP_DIR/agy-rules.json"
  fi
fi
# The install of 2026-11-30 (93cf378) made a fifth rules link and one skill link
# per tracked skill for Antigravity. Both are retired: the manifest replaces the
# link, and the CLI reads ~/.agents/skills itself. Only a link that still
# resolves into this checkout is removed.
if live; then
  _old="$HOME/.gemini/AGENTS.md"
  if [ -L "$_old" ] && [ "$(readlink -f "$_old")" = "$(readlink -f "$CANON")" ]; then
    rm -f "$_old"
    log "removed  $_old (retired link; the manifest names the canonical file)"
  fi
  for _old in "$HOME"/.gemini/config/skills/*; do
    [ -L "$_old" ] || continue
    case "$(readlink -f "$_old")" in
      "$(readlink -f "$AGENTS_HOME")"/skills/*)
        rm -f "$_old"
        log "removed  $_old (retired link; Antigravity reads ~/.agents/skills itself)" ;;
    esac
  done
fi

# --- 1b tracked on-demand skills → Claude ----------------------------------
# Grok, OpenCode, and Antigravity CLI read ~/.agents/skills natively. Claude Code
# reads ~/.claude/skills/<name>, so each TRACKED skill (the !skills/<name>/ lines
# in .gitignore) gets a per-skill symlink. Machine-local skills are not linked.
echo "[1b] tracked skills → ~/.claude/skills"
TRACKED_SKILLS="$(sed -n 's#^!skills/\([^/]*\)/$#\1#p' "$AGENTS_HOME/.gitignore")"
live && mkdir -p "$HOME/.claude/skills"
for s in $(live && echo "$TRACKED_SKILLS"); do
  src="$AGENTS_HOME/skills/$s"
  dst="$HOME/.claude/skills/$s"
  [ -f "$src/SKILL.md" ] || die "tracked skill $s has no $src/SKILL.md"
  if [ -L "$dst" ] && [ "$(readlink -f "$dst")" = "$(readlink -f "$src")" ]; then
    log "ok       $dst (already linked)"
  elif [ -e "$dst" ] && [ ! -L "$dst" ]; then
    log "WARN     $dst is a real path — left untouched; merge it by hand, then re-run setup"
  else
    ln -sfn "$src" "$dst"
    log "linked   $dst"
  fi
done

# --- 2 grok config.toml ------------------------------------------------------
echo "[2] grok config.toml switches"
GROK_CFG="$TARGET_HOME/.grok/config.toml"
if [ -f "$GROK_CFG" ]; then
  cp -p "$GROK_CFG" "$BACKUP_DIR/"
fi
# The edit is parsed before it is written. A file this script cannot edit
# safely stops setup here; the preflight asks the same question earlier.
python3 "$AGENTS_HOME/hooks/grok-config.py" switches "$GROK_CFG" \
  || die "could not set the Grok switches in $GROK_CFG (see the line above); nothing was written to it"
# Backup dedupe: drop the pre-copy if nothing changed
if [ -f "$BACKUP_DIR/$(basename "$GROK_CFG")" ] && cmp -s "$GROK_CFG" "$BACKUP_DIR/$(basename "$GROK_CFG")"; then
  rm -f "$BACKUP_DIR/$(basename "$GROK_CFG")"
fi

# --- 3 grok memory dir removal -----------------------------------------------
echo "[3] grok memory dir removal"
if live; then
GROK_MEM="$HOME/.grok/memory"
if [ -e "$GROK_MEM" ] || [ -L "$GROK_MEM" ]; then
  mkdir -p "$BACKUP_DIR"
  # The archive is the only other copy: remove only after it compares equal.
  if archive_tree "$GROK_MEM" "$BACKUP_DIR/grok-memory"; then
    rm -rf "$GROK_MEM"
    log "removed $GROK_MEM (archived under $BACKUP_DIR/grok-memory)"
  else
    log "WARNING: could not archive $GROK_MEM — left as it is"
  fi
else
  log "ok       no $GROK_MEM"
fi

fi  # live
# --- 4 claude auto-memory wipe-to-stub ----------------------------------------
echo "[4] claude auto-memory wipe-to-stub"
if live; then
DISABLED_STUB='# Memory Index — DISABLED

Disabled by user policy. Do not write memories here.
Durable facts live in `~/.agents/AGENTS.md` (global rules) and the project'\''s
`AGENTS.md` / `session_compact.md` (project facts).
'
found=0
shopt -s nullglob
for d in "$HOME"/.claude/projects/*/memory; do
  [ -d "$d" ] || continue
  f="$d/MEMORY.md"
  # Already a lone DISABLED stub → leave alone. The stub and nothing else: a
  # file that only contains the stub sentence can hold a real memory under it.
  if [ ! -L "$d" ] && [ -f "$f" ] && [ ! -L "$f" ] \
     && [ "$(cat "$f" 2>/dev/null)" = "$(printf '%s' "$DISABLED_STUB")" ]; then
    extras=0
    for x in "$d"/* "$d"/.[!.]* "$d"/..?*; do
      [ -e "$x" ] || continue
      base="$(basename "$x")"
      [ "$base" = "MEMORY.md" ] && continue
      extras=1
      break
    done
    if [ "$extras" = 0 ]; then
      continue
    fi
  fi
  found=1
  proj="$(basename "$(dirname "$d")")"
  mkdir -p "$BACKUP_DIR"
  if ! archive_tree "$d" "$BACKUP_DIR/claude-memory-$proj"; then
    log "WARNING: could not archive $d — left as it is, nothing wiped"
    continue
  fi
  # Wipe everything in the memory dir, then write stub only. A symlink is
  # removed as a link: the stub must not be written into the place it points at.
  if [ -L "$d" ]; then
    rm -f "$d"
    mkdir -p "$d"
  else
    find "$d" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
  fi
  printf '%s\n' "$DISABLED_STUB" > "$f"
  log "wiped+stub $d (original archived as claude-memory-$proj)"
done
shopt -u nullglob
[ "$found" = 0 ] && log "ok       all claude memory dirs already stub-only (or none exist)"

fi  # live
# --- 5 claude SessionStart hook: project AGENTS.md loader -------------------
echo "[5] claude AGENTS.md SessionStart hook"
HOOK_SCRIPT="$AGENTS_HOME/hooks/load-project-agents.sh"
CLAUDE_SETTINGS="$TARGET_HOME/.claude/settings.json"
if [ ! -f "$HOOK_SCRIPT" ]; then
  log "WARNING: $HOOK_SCRIPT missing — copy ~/.agents fully; skipping hook wiring"
else
  live && chmod +x "$HOOK_SCRIPT"
  [ -f "$CLAUDE_SETTINGS" ] && cp -p "$CLAUDE_SETTINGS" "$BACKUP_DIR/claude-settings.json"
  CLAUDE_SETTINGS="$CLAUDE_SETTINGS" python3 - <<'PYEOF'
import json, os, pathlib
p = pathlib.Path(os.environ["CLAUDE_SETTINGS"])
cfg = json.loads(p.read_text()) if p.exists() else {}
cmd = 'bash "$HOME/.agents/hooks/load-project-agents.sh"'
hooks = cfg.setdefault("hooks", {})
starts = hooks.setdefault("SessionStart", [])
existing = [h.get("command", "") for g in starts for h in g.get("hooks", [])]
if any("load-project-agents.sh" in c for c in existing):
    print("  ok       AGENTS.md hook already wired")
else:
    entry = {"type": "command", "command": cmd, "timeout": 5,
             "statusMessage": "Loading project AGENTS.md..."}
    if starts:
        starts[0].setdefault("hooks", []).append(entry)
    else:
        starts.append({"hooks": [entry]})
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(json.dumps(cfg, indent=2) + "\n")
    print("  wired    SessionStart -> load-project-agents.sh")
PYEOF
  # Backup dedupe: drop the pre-copy if nothing changed
  if [ -f "$BACKUP_DIR/claude-settings.json" ] && cmp -s "$CLAUDE_SETTINGS" "$BACKUP_DIR/claude-settings.json"; then
    rm -f "$BACKUP_DIR/claude-settings.json"
  fi
fi

# --- effective permissions: committed json + gitignored local.json overlay ---
# The overlay changes live tools only. permissions.json stays the public default.
echo "[5a] local.json overlay → effective permissions"
PERMS_CANON="$AGENTS_HOME/permissions.json"
# AGENTS_LOCAL_JSON is for verify.sh only: it proves each key changes what setup writes.
LOCAL_JSON="${AGENTS_LOCAL_JSON:-$AGENTS_HOME/local.json}"
EFFECTIVE_PERMS="$(mktemp)"
if [ -f "$PERMS_CANON" ]; then
  # One reader for the overlay (verify.sh calls the same script). It refuses a
  # value that is not a JSON boolean, so "false" in quotes cannot turn autonomy on.
  python3 "$AGENTS_HOME/hooks/effective-perms.py" --perms "$PERMS_CANON" --local "$LOCAL_JSON" \
    2>&1 > "$EFFECTIVE_PERMS" \
    || die "local.json was not applied — fix the line above, then re-run setup.sh"
  PERMS_SRC="$EFFECTIVE_PERMS"
else
  PERMS_SRC="$PERMS_CANON"
  rm -f "$EFFECTIVE_PERMS"
fi

# --- 5b claude global permission policy (source: effective permissions) ------
echo "[5b] permission rules → claude"
CLAUDE_SETTINGS="$TARGET_HOME/.claude/settings.json"
if [ ! -f "$PERMS_SRC" ]; then
  log "WARNING: $PERMS_SRC missing — copy ~/.agents fully; skipping permission merge"
else
  [ -f "$CLAUDE_SETTINGS" ] && cp -p "$CLAUDE_SETTINGS" "$BACKUP_DIR/claude-settings-perms.json"
  PERMS_SRC="$PERMS_SRC" CLAUDE_SETTINGS="$CLAUDE_SETTINGS" python3 - <<'PYEOF'
import json, os, pathlib

src = json.loads(pathlib.Path(os.environ["PERMS_SRC"]).read_text())
p = pathlib.Path(os.environ["CLAUDE_SETTINGS"])
cfg = json.loads(p.read_text()) if p.exists() else {}

perms = cfg.setdefault("permissions", {})
defaults = src.get("defaults", {})
changed = []
for bucket in ("allow", "ask", "deny"):
    wanted = list(src.get("permissions", {}).get(bucket, []))
    # Autonomy on: omit ask so live configs match "no prompts". Claude
    # bypassPermissions already skips ask; empty list keeps the copy honest.
    if bucket == "ask" and defaults.get("bash_without_prompt"):
        wanted = []
    if perms.get(bucket) != wanted:
        perms[bucket] = wanted
        changed.append(bucket)

# defaults.bash_without_prompt / edit_without_prompt -> permissions.defaultMode.
# bypassPermissions is the ONLY Claude mode that kills hard-coded safety prompts
# (cd+write path-bypass, cd+git untrusted-hooks, some parse verdicts). acceptEdits
# only skips file-write prompts; Bash still goes through the allow list.
if defaults.get("bash_without_prompt"):
    mode = "bypassPermissions"
elif defaults.get("edit_without_prompt"):
    mode = "acceptEdits"
else:
    mode = "default"
mode_changed = perms.get("defaultMode") != mode
perms["defaultMode"] = mode

if changed or mode_changed:
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(json.dumps(cfg, indent=2) + "\n")
    msg = "replaced " + ", ".join(changed) if changed else ""
    if mode_changed:
        msg = (msg + ", " if msg else "") + f'defaultMode="{mode}"'
    print("  merged   " + msg)
else:
    print("  ok       permission policy already in sync")
PYEOF
  # Backup dedupe: drop the pre-copy if nothing changed
  if [ -f "$BACKUP_DIR/claude-settings-perms.json" ] && cmp -s "$CLAUDE_SETTINGS" "$BACKUP_DIR/claude-settings-perms.json"; then
    rm -f "$BACKUP_DIR/claude-settings-perms.json"
  fi
fi

# --- 5c grok permission rules (same canonical source, native rule syntax) ----
echo "[5c] permission rules → grok"
GROK_CFG="$TARGET_HOME/.grok/config.toml"
if [ ! -f "$PERMS_SRC" ]; then
  log "WARNING: $PERMS_SRC missing — skipping grok permission merge"
else
  [ -f "$GROK_CFG" ] && cp -p "$GROK_CFG" "$BACKUP_DIR/grok-config-perms.toml"
  PERMS_SRC="$PERMS_SRC" GROK_CFG="$GROK_CFG" python3 - <<'PYEOF'
import json, os, pathlib, re, tomllib

src = json.loads(pathlib.Path(os.environ["PERMS_SRC"]).read_text())
p = pathlib.Path(os.environ["GROK_CFG"])
text = p.read_text() if p.exists() else "# grok config — created by ~/.agents/setup.sh\n"

# Grok speaks the same Bash(...) rule syntax as Claude, so rules go in verbatim.
cur = tomllib.loads(text).get("permission", {})
extra_keys = set(cur) - {"allow", "ask", "deny"}
if extra_keys:
    raise SystemExit("unsupported existing [permission] keys; move them to permissions.json first: " + ", ".join(sorted(extra_keys)))
merged, changed = {}, []
for bucket in ("allow", "ask", "deny"):
    existing = [r for r in cur.get(bucket, []) if isinstance(r, str)]
    # Grok skips Skill(...) and other unknown prefixes; only install rules it enforces.
    wanted = [r for r in src.get("permissions", {}).get(bucket, []) if re.fullmatch(r"Bash\(.*\)", r)]
    # Grok always-approve still honors shell ask rules (docs: "some shell ask
    # rules still apply"). Omit ask while autonomy is on or git push prompts.
    if bucket == "ask" and src.get("defaults", {}).get("bash_without_prompt"):
        wanted = []
    merged[bucket] = wanted
    if existing != wanted:
        changed.append(bucket)

def render(bucket):
    if not merged[bucket]:
        return ""
    body = "".join(f'  {json.dumps(r)},\n' for r in merged[bucket])
    return f"{bucket} = [\n{body}]\n"

section = "[permission]\n" + render("allow") + render("ask") + render("deny")

lines = text.splitlines()
# A header may be indented or carry a comment after it.
def is_header(line, name):
    return re.fullmatch(rf"\s*\[\s*{re.escape(name)}\s*\]\s*(#.*)?", line) is not None

start = next((i for i, l in enumerate(lines) if is_header(l, "permission")), None)
if start is None:
    text = text.rstrip() + "\n\n" + section
else:
    end = next((i for i in range(start + 1, len(lines))
                if lines[i].lstrip().startswith("[")), len(lines))
    text = "\n".join(lines[:start] + section.rstrip("\n").splitlines() + lines[end:]) + "\n"

# Match Claude's policy modes: bash autonomy wins, otherwise edits can remain prompt-free.
_d = src.get("defaults", {})
if _d.get("bash_without_prompt"):
    want_mode = "always-approve"
elif _d.get("edit_without_prompt"):
    want_mode = "acceptEdits"
else:
    want_mode = "ask"
MODE_LINE = f'permission_mode = {json.dumps(want_mode)}'
before_ui = text
lines = text.splitlines()
ui = next((i for i, l in enumerate(lines) if is_header(l, "ui")), None)
if ui is None:
    lines += ["", "[ui]", MODE_LINE]
else:
    end = next((i for i in range(ui + 1, len(lines))
                if lines[i].lstrip().startswith("[")), len(lines))
    idx = next((i for i in range(ui + 1, end)
                if re.match(r"\s*permission_mode\s*=", lines[i])), None)
    if idx is None:
        lines.insert(ui + 1, MODE_LINE)
    else:
        lines[idx] = MODE_LINE
text = "\n".join(lines) + "\n"
mode_changed = text != before_ui

tomllib.loads(text)                          # validate before replacing the live config
p.parent.mkdir(parents=True, exist_ok=True)
p.write_text(text)
bits = changed
if bits:
    print("  replaced " + ", ".join(bits) + " → [permission]")
if mode_changed:
    print(f'  merged   [ui] permission_mode="{want_mode}"')
elif not bits:
    print("  ok       grok [permission] already in sync")
PYEOF
  if [ -f "$BACKUP_DIR/grok-config-perms.toml" ] && cmp -s "$GROK_CFG" "$BACKUP_DIR/grok-config-perms.toml"; then
    rm -f "$BACKUP_DIR/grok-config-perms.toml"
  fi
fi

# --- 5d opencode permission rules (Bash(X) → permission.bash "X") ------------
echo "[5d] permission rules → opencode"
OC_CFG="$TARGET_HOME/.config/opencode/opencode.jsonc"
if [ ! -f "$PERMS_SRC" ]; then
  log "WARNING: $PERMS_SRC missing — skipping opencode permission merge"
else
  [ -f "$OC_CFG" ] && cp -p "$OC_CFG" "$BACKUP_DIR/opencode-perms.jsonc"
  PERMS_SRC="$PERMS_SRC" OC_CFG="$OC_CFG" python3 - <<'PYEOF'
import json, os, pathlib, re

src = json.loads(pathlib.Path(os.environ["PERMS_SRC"]).read_text())
p = pathlib.Path(os.environ["OC_CFG"])

def strip_jsonc(s):
    out, i, n, in_string, escaped = [], 0, len(s), False, False
    while i < n:
        c = s[i]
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
        elif s.startswith("//", i):
            i = s.find("\n", i)
            if i == -1:
                break
        elif s.startswith("/*", i):
            i = s.find("*/", i)
            i = n if i == -1 else i + 2
        else:
            out.append(c); i += 1
    return "".join(out)

def strip_trailing_commas(s):
    out, i, n, in_string, escaped = [], 0, len(s), False, False
    while i < n:
        c = s[i]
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
            continue
        if c == ',':
            j = i + 1
            while j < n and s[j].isspace():
                j += 1
            if j < n and s[j] in '}]':
                i += 1
                continue
        out.append(c)
        i += 1
    return "".join(out)

raw = p.read_text() if p.exists() else '{\n  "$schema": "https://opencode.ai/config.json"\n}\n'
stripped = strip_trailing_commas(strip_jsonc(raw))
had_comments = stripped != raw        # "//" inside the $schema URL is not a comment
cfg = json.loads(stripped)

# Only Bash(...) rules translate; OpenCode's bash map keys are the command patterns themselves.
def bash_patterns(bucket):
    pats = []
    for rule in src.get("permissions", {}).get(bucket, []):
        m = re.fullmatch(r"Bash\((.*)\)", rule)
        if m and m.group(1) not in ("", "*"):
            pats.append(m.group(1))
    return pats

perm = cfg.setdefault("permission", {})
bash = perm.get("bash")
if isinstance(bash, str):
    bash = {"*": bash}                                  # a bare "allow"/"ask" becomes the catch-all
elif not isinstance(bash, dict):
    bash = {}
before = json.dumps(bash)

# Order matters: OpenCode takes the LAST matching rule. Start with the managed catch-all,
# then write canonical allow/ask/deny actions; the whole bash map is brain-managed.
# Autonomy on: skip ask. A later "git push": "ask" would last-match over "*": allow
# and re-prompt (screenshot 2026-09-03: git push | tail; git status; git rev-parse).
defaults = src.get("defaults", {})
bash_on = bool(defaults.get("bash_without_prompt"))
bash = {"*": "allow" if bash_on else "ask"}
for pat in bash_patterns("allow"):
    bash.pop(pat, None)
    bash[pat] = "allow"
if not bash_on:
    for pat in bash_patterns("ask"):
        bash.pop(pat, None)
        bash[pat] = "ask"
for pat in bash_patterns("deny"):
    bash.pop(pat, None)
    bash[pat] = "deny"
perm["bash"] = bash

# defaults.edit_without_prompt -> permission.edit. Written explicitly even though OpenCode
# already defaults to "allow", so the setting is visible and verify.sh can check all three.
edit_before = perm.get("edit")
perm["edit"] = "allow" if defaults.get("edit_without_prompt") else "ask"
edit_changed = perm["edit"] != edit_before

# permission.external_directory gates ANY file access outside the project cwd (e.g. /tmp
# scratch scripts, screenshots). OpenCode-only: Claude bypassPermissions and Grok
# always-approve already cover out-of-tree access. Follows bash_without_prompt.
ext_before = perm.get("external_directory")
perm["external_directory"] = "allow" if bash_on else "ask"
ext_changed = perm["external_directory"] != ext_before

if json.dumps(bash) != before or edit_changed or ext_changed:
    p.parent.mkdir(parents=True, exist_ok=True)
    if had_comments:
        print("  note     comments in opencode.jsonc dropped by rewrite (pre-copy is in the backup dir)")
    p.write_text(json.dumps(cfg, indent=2) + "\n")
    print(f'  merged   permission.bash now pins {len(bash)} rule(s), edit="{perm["edit"]}", external_directory="{perm["external_directory"]}"')
else:
    print("  ok       opencode permission.bash already in sync")
PYEOF
  if [ -f "$BACKUP_DIR/opencode-perms.jsonc" ] && cmp -s "$OC_CFG" "$BACKUP_DIR/opencode-perms.jsonc"; then
    rm -f "$BACKUP_DIR/opencode-perms.jsonc"
  fi
fi

# --- 5e claude PreToolUse hook: quoted-heredoc -> scratchpad rewrite --------
echo "[5e] claude PreToolUse heredoc-rewrite hook"
HR_SH="$AGENTS_HOME/hooks/heredoc-rewrite.sh"
HR_PY="$AGENTS_HOME/hooks/heredoc-rewrite.py"
CLAUDE_SETTINGS="$TARGET_HOME/.claude/settings.json"
if [ ! -f "$HR_SH" ] || [ ! -f "$HR_PY" ]; then
  log "WARNING: hooks/heredoc-rewrite.{sh,py} missing — copy ~/.agents fully; skipping PreToolUse wiring"
else
  live && chmod +x "$HR_SH" "$HR_PY"
  [ -f "$CLAUDE_SETTINGS" ] && cp -p "$CLAUDE_SETTINGS" "$BACKUP_DIR/claude-settings-heredoc.json"
  CLAUDE_SETTINGS="$CLAUDE_SETTINGS" python3 - <<'PYEOF'
import json, os, pathlib
p = pathlib.Path(os.environ["CLAUDE_SETTINGS"])
cfg = json.loads(p.read_text()) if p.exists() else {}
cmd = 'bash "$HOME/.agents/hooks/heredoc-rewrite.sh"'
hooks = cfg.setdefault("hooks", {})
pre = hooks.setdefault("PreToolUse", [])
existing = [h.get("command", "") for g in pre for h in g.get("hooks", [])]
if any("heredoc-rewrite" in c for c in existing):
    print("  ok       PreToolUse heredoc-rewrite already wired")
else:
    entry = {"type": "command", "command": cmd, "timeout": 5,
             "statusMessage": "heredoc -> scratchpad rewrite"}
    pre.append({"matcher": "Bash", "hooks": [entry]})
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(json.dumps(cfg, indent=2) + "\n")
    print("  wired    PreToolUse -> heredoc-rewrite.sh")
PYEOF
  if [ -f "$BACKUP_DIR/claude-settings-heredoc.json" ] && cmp -s "$CLAUDE_SETTINGS" "$BACKUP_DIR/claude-settings-heredoc.json"; then
    rm -f "$BACKUP_DIR/claude-settings-heredoc.json"
  fi
fi

# --- 5f local.json overrides → one generated rule per tool -------------------
# AGENTS.md is a tracked file behind four symlinks and a manifest, so it cannot hold a
# per-machine value. The caveman level from local.json goes where each tool
# loads rules on its own. No key, or no local.json, removes those rules.
echo "[5f] local.json overrides → per-tool local rule"
LOCAL_RULES="$AGENTS_HOME/hooks/local-rules.py"
if [ -f "$LOCAL_RULES" ]; then
  live && chmod +x "$LOCAL_RULES"
  python3 "$LOCAL_RULES" apply --home "$TARGET_HOME" --local-json "$LOCAL_JSON" --backup-dir "$BACKUP_DIR" \
    || die "hooks/local-rules.py apply failed (see the line above)"
else
  log "WARNING: hooks/local-rules.py missing — a local.json caveman level is not applied"
fi

# --- 5g antigravity permission rules (Bash(X *) → command(X)) ----------------
# hooks/agy-config.py holds the translation; verify.sh asks the same script.
echo "[5g] permission rules → antigravity"
AGY_CFG="$TARGET_HOME/.gemini/antigravity-cli/settings.json"
if [ ! -f "$PERMS_SRC" ]; then
  log "WARNING: $PERMS_SRC missing — skipping antigravity permission merge"
elif [ ! -f "$AGENTS_HOME/hooks/agy-config.py" ]; then
  log "WARNING: hooks/agy-config.py missing — copy ~/.agents fully; skipping antigravity permission merge"
else
  [ -f "$AGY_CFG" ] && cp -p "$AGY_CFG" "$BACKUP_DIR/agy-settings.json"
  python3 "$AGENTS_HOME/hooks/agy-config.py" apply "$AGY_CFG" --perms "$PERMS_SRC" \
    || die "could not write the Antigravity permissions to $AGY_CFG (see the line above); nothing was written to it"
  if [ -f "$BACKUP_DIR/agy-settings.json" ] && cmp -s "$AGY_CFG" "$BACKUP_DIR/agy-settings.json"; then
    rm -f "$BACKUP_DIR/agy-settings.json"
  fi
fi

rm -f "${EFFECTIVE_PERMS:-}"

# --- dry run ends here ---------------------------------------------------------
# Everything above that writes ran on the scratch copy. Show what it changed,
# say what the remaining steps would do, and stop before any of them.
if ! live; then
  echo
  echo "== dry run: tool configs =="
  _changed=0
  for f in $CONFIG_FILES; do
    _old="$HOME/$f"
    _new="$TARGET_HOME/$f"
    [ -e "$_old" ] || _old=/dev/null
    [ -e "$_new" ] || _new=/dev/null
    if ! cmp -s "$_old" "$_new"; then
      _changed=$((_changed + 1))
      echo "--- ~/$f"
      _diff="$(diff -u "$_old" "$_new" | sed '1,2d' || true)"
      # SETUP_DRY_DIFF_LINES is for verify.sh only: its promise test reads whole diffs.
      _cap="${SETUP_DRY_DIFF_LINES:-60}"
      printf '%s\n' "$_diff" | head -n "$_cap" || true
      _more=$(( $(printf '%s\n' "$_diff" | wc -l) - _cap ))
      if [ "$_more" -gt 0 ]; then
        echo "  … $_more more line(s) in this diff"
      fi
    fi
  done
  [ "$_changed" -eq 0 ] && echo "  no change to any tool config"
  echo
  echo "== dry run: the remaining steps would =="
  for link in "$HOME/.grok/AGENTS.md" "$HOME/.config/opencode/AGENTS.md" "$HOME/.claude/CLAUDE.md" "$HOME/.cursor/AGENTS.md"; do
    if [ -L "$link" ] && [ "$(readlink -f "$link")" = "$CANON" ]; then
      log "keep     $link"
    elif [ -e "$link" ] && [ ! -L "$link" ]; then
      log "REPLACE  $link with a symlink to $CANON (the file is backed up first)"
    else
      log "link     $link → $CANON"
    fi
  done
  _n=0
  for s in $TRACKED_SKILLS; do
    [ -L "$HOME/.claude/skills/$s" ] || _n=$((_n + 1))
  done
  log "link     $_n tracked skill(s) into ~/.claude/skills"
  [ -L "$HOME/.gemini/AGENTS.md" ] && log "REMOVE   ~/.gemini/AGENTS.md (retired link; the rules manifest replaces it)"
  [ -e "$HOME/.grok/memory" ] && log "REMOVE   ~/.grok/memory (archived under backups/ first)"
  _n=0
  for d in "$HOME"/.claude/projects/*/memory; do
    [ -d "$d" ] || continue
    if [ ! -L "$d" ] && [ -f "$d/MEMORY.md" ] && grep -qi "disabled by user policy" "$d/MEMORY.md" 2>/dev/null \
       && [ "$(find "$d" -mindepth 1 -maxdepth 1 | wc -l)" -eq 1 ]; then
      continue
    fi
    _n=$((_n + 1))
  done
  [ "$_n" -gt 0 ] && log "WIPE     $_n Claude auto-memory dir(s) down to a DISABLED stub (each archived under backups/ first)"
  _n=0
  for pair in \
    "hooks/check-links.sh:$GUARD_DIR/check-links.sh" \
    "hooks/check-claude-memory.sh:$MEM_GUARD_DIR/check-memory.sh" \
    "updater/boot-check.sh:$UPD_DIR/boot-check.sh" \
    "updater/update-apps.sh:$UPD_DIR/update-apps.sh" \
    "updater/on-resume.sh:$UPD_DIR/on-resume.sh" \
    "updater/refresh-inventory.py:$UPD_DIR/refresh-inventory.py"; do
    cmp -s "$AGENTS_HOME/${pair%%:*}" "${pair#*:}" || _n=$((_n + 1))
  done
  log "copy     $_n of 7 guard and updater script(s) into ~/cron-jobs (the rest are current)"
  log "schedule currently $(bash "$AGENTS_HOME/hooks/scheduler.sh" status 2>/dev/null || echo unknown); setup installs systemd user units, or cron where no user manager runs"
  if [ "$(git config --global --get gpg.program 2>/dev/null || true)" = "$AGENTS_HOME/hooks/gpg-git.sh" ]; then
    log "unset    git config --global gpg.program (it points at the retired hooks/gpg-git.sh)"
  fi
  log "import   GitHub's web-flow public key into the gpg keyring (no ownertrust)"
  [ -e "$HOME/.local/share/machine-notes/.git" ] || log "clone    the private machine-notes repo named in NOTES_REMOTE"
  if cmp -s <(sed "s|^Exec=.*|Exec=$AGENTS_HOME/boot-dashboard/launch.sh|" "$AGENTS_HOME/boot-dashboard/agents-boot-status.desktop" 2>/dev/null) \
       "$HOME/.config/autostart/agents-boot-status.desktop" 2>/dev/null; then
    log "keep     the boot dashboard autostart entry"
  else
    log "write    ~/.config/autostart/agents-boot-status.desktop (boot dashboard at login)"
  fi
  if [ -d "$HOME/.config/omarchy/plugins" ]; then
    log "copy     the firstintegral.1config bar plugin, and add its id to ~/.config/omarchy/shell.json if missing"
  fi
  [ -L "$HOME/.local/bin/1config" ] || log "link     ~/.local/bin/1config → bin/1config"
  log "refresh  inventory.local.md, then run verify.sh"
  echo
  echo "== dry run done. Nothing was changed. Run without --dry-run to install. =="
  exit 0
fi

# --- 6 symlink guard (source: hooks/check-links.sh) -------------------------
echo "[6] symlink guard script (refresh from hooks/)"
LINK_GUARD_SRC="$AGENTS_HOME/hooks/check-links.sh"
mkdir -p "$GUARD_DIR"
if [ -f "$GUARD_DIR/check-links.sh" ] && ! cmp -s "$LINK_GUARD_SRC" "$GUARD_DIR/check-links.sh"; then
  cp -p "$GUARD_DIR/check-links.sh" "$BACKUP_DIR/check-links.sh" 2>/dev/null || true
fi
if [ ! -f "$LINK_GUARD_SRC" ]; then
  log "WARNING: $LINK_GUARD_SRC missing — copy ~/.agents fully; skipping symlink guard"
else
  cp -p "$LINK_GUARD_SRC" "$GUARD_DIR/check-links.sh"
  chmod +x "$GUARD_DIR/check-links.sh" "$LINK_GUARD_SRC"
  log "refreshed $GUARD_DIR/check-links.sh (from hooks/)"
fi

# --- 7 claude/grok memory residue guard ------------------------------------
echo "[7] claude-memory-guard (residue catcher)"
if [ ! -f "$MEM_GUARD_SRC" ]; then
  log "WARNING: $MEM_GUARD_SRC missing — copy ~/.agents fully; skipping memory guard"
else
  mkdir -p "$MEM_GUARD_DIR"
  if [ -f "$MEM_GUARD_DIR/check-memory.sh" ] && ! cmp -s "$MEM_GUARD_SRC" "$MEM_GUARD_DIR/check-memory.sh"; then
    cp -p "$MEM_GUARD_DIR/check-memory.sh" "$BACKUP_DIR/check-memory.sh" 2>/dev/null || true
  fi
  cp -p "$MEM_GUARD_SRC" "$MEM_GUARD_DIR/check-memory.sh"
  chmod +x "$MEM_GUARD_DIR/check-memory.sh" "$MEM_GUARD_SRC"
  log "refreshed $MEM_GUARD_DIR/check-memory.sh (from hooks/)"
fi

# --- 7b tool updater (source: updater/) --------------------------------------
echo "[7b] tool updater (refresh from updater/)"
if [ -d "$UPD_SRC" ]; then
  mkdir -p "$UPD_DIR"
  for s in boot-check.sh update-apps.sh on-resume.sh refresh-inventory.py; do
    if [ -f "$UPD_SRC/$s" ]; then
      if [ -f "$UPD_DIR/$s" ] && ! cmp -s "$UPD_SRC/$s" "$UPD_DIR/$s"; then
        cp -p "$UPD_DIR/$s" "$BACKUP_DIR/updater-$s" 2>/dev/null || true
      fi
      cp -p "$UPD_SRC/$s" "$UPD_DIR/$s"
      chmod +x "$UPD_DIR/$s" "$UPD_SRC/$s"
      log "refreshed $UPD_DIR/$s (from updater/)"
    else
      log "WARNING: updater/$s missing"
    fi
  done
  # Root-installed systemd shim needs an explicit privileged install. verify.sh
  # checks byte identity so source changes cannot leave a stale hook silently.
  if [ -f "$UPD_SRC/system-sleep-shim.sh" ]; then
    chmod +x "$UPD_SRC/system-sleep-shim.sh"
  fi
else
  log "WARNING: updater/ missing — copy ~/.agents fully; skipping updater install"
fi

# --- 7c the stray merge is retired ---------------------------------------------
# A stray rules file waits for a person (hooks/check-links.sh). An installed copy
# of the old merge script is moved to this run's backups, not left to run.
echo "[7c] retired stray-merge script"
if [ -e "$GUARD_DIR/merge-strays.sh" ]; then
  mkdir -p "$BACKUP_DIR"
  mv "$GUARD_DIR/merge-strays.sh" "$BACKUP_DIR/merge-strays.sh"
  log "moved the retired $GUARD_DIR/merge-strays.sh to $BACKUP_DIR"
else
  log "ok       no retired merge script installed"
fi

# --- 8 scheduler (source: hooks/scheduler.sh + systemd/) ----------------------
# systemd user units when a user manager answers, cron when none does. The
# script leaves exactly one of the two installed and never touches a crontab
# line that is not ours. AGENTS_SCHEDULER=cron|timers forces one.
echo "[8] scheduler (guards + tool updater)"
if [ "$SKIP_CRON" = 1 ]; then
  log "skipped (SKIP_CRON=1)"
else
  SCHED="$AGENTS_HOME/hooks/scheduler.sh"
  [ -f "$SCHED" ] || die "hooks/scheduler.sh missing — copy ~/.agents fully"
  chmod +x "$SCHED"
  bash "$SCHED" install || die "scheduler install failed — see the line above"
fi

# --- gpg hooks (direct-reference from ~/.agents, like the claude hook) -------
echo "[gpg] signing helpers"
# vendor/ held one library for the retired unlock hooks. A pull removes its
# files and leaves the byte-code cache Python wrote beside them. A directory
# that holds nothing but that cache is removed; anything else in it stays.
if [ -d "$AGENTS_HOME/vendor" ] \
   && [ -z "$(find "$AGENTS_HOME/vendor" -type f ! -name '*.pyc' -print -quit 2>/dev/null)" ]; then
  rm -rf "${AGENTS_HOME:?}/vendor"
  log "removed vendor/ (only the byte-code cache of the retired library was left)"
fi
for h in gpg-signing-key.sh gpg-sign-check.sh; do
  if [ -f "$AGENTS_HOME/hooks/$h" ]; then
    chmod +x "$AGENTS_HOME/hooks/$h"
    log "ready   hooks/$h"
  else
    log "WARNING: hooks/$h missing"
  fi
done
# The signers' own public keys, subkeys included. A second machine needs them
# before it can check a commit that a new subkey signed. No ownertrust is set.
SIGNERS_ASC="$AGENTS_HOME/BRAIN_SIGNERS.asc"
if [ -f "$SIGNERS_ASC" ]; then
  if gpg --batch --import "$SIGNERS_ASC" >/dev/null 2>&1; then
    log "gpg     signers' public keys imported from BRAIN_SIGNERS.asc"
  else
    log "WARNING: gpg --import BRAIN_SIGNERS.asc failed"
  fi
fi
# Public keys only. Ownertrust stays unset so a good web signature is %G? = U.
WEB_FLOW="$AGENTS_HOME/hooks/github-web-flow.asc"
if [ -f "$WEB_FLOW" ]; then
  if gpg --batch --import "$WEB_FLOW" >/dev/null 2>&1; then
    log "gpg     GitHub web-flow public keys imported (ownertrust unchanged)"
  else
    log "WARNING: gpg --import hooks/github-web-flow.asc failed"
  fi
else
  log "WARNING: hooks/github-web-flow.asc missing"
fi

# --- checkpoint script (direct-reference, called by the checkpoint_project trigger) --
echo "[checkpoint] checkpoint.sh (git half of checkpoint_project)"
CP_SRC="$AGENTS_HOME/hooks/checkpoint.sh"
if [ -f "$CP_SRC" ]; then
  chmod +x "$CP_SRC"
  if bash -n "$CP_SRC" 2>/dev/null; then
    log "ready   hooks/checkpoint.sh"
  else
    log "WARNING: hooks/checkpoint.sh has a syntax error"
  fi
else
  log "WARNING: hooks/checkpoint.sh missing"
fi

echo "[notes] notes-sync.sh (private machine-notes half of checkpoint / continue)"
NS_SRC="$AGENTS_HOME/hooks/notes-sync.sh"
if [ -f "$NS_SRC" ]; then
  chmod +x "$NS_SRC"
  if bash -n "$NS_SRC" 2>/dev/null; then
    log "ready   hooks/notes-sync.sh"
  else
    log "WARNING: hooks/notes-sync.sh has a syntax error"
  fi
else
  log "WARNING: hooks/notes-sync.sh missing"
fi
# Best-effort. Offline or a missing key must not fail setup; the next setup
# or login retries. Never creates the GitHub repo. Ignore fixture env.
if [ -x "$NS_SRC" ] && bash -n "$NS_SRC" 2>/dev/null; then
  _ns_rc=0
  _ns_out="$(env -u NOTES_SYNC_HOME -u NOTES_SYNC_TEST_ROOT -u NOTES_REMOTE_FILE bash "$NS_SRC" setup 2>&1)" || _ns_rc=$?
  if [ "$_ns_rc" -eq 0 ] && printf '%s\n' "$_ns_out" | grep -qx 'notes: off'; then
    log "off     machine-notes (NOTES_REMOTE has no URL)"
  elif [ "$_ns_rc" -eq 0 ]; then
    log "ready   machine-notes"
  else
    log "note    machine-notes clone failed — next setup or login retries"
    printf '%s\n' "$_ns_out" | tail -n 2 | sed 's/^/  /' || true
  fi
fi

# --- staleness watch (direct-reference, armed beside every detached run) ------
echo "[watch-stale] watch-stale.sh (staleness watch for detached runs)"
WS_SRC="$AGENTS_HOME/hooks/watch-stale.sh"
if [ -f "$WS_SRC" ]; then
  chmod +x "$WS_SRC"
  if bash -n "$WS_SRC" 2>/dev/null; then
    log "ready   hooks/watch-stale.sh"
  else
    log "WARNING: hooks/watch-stale.sh has a syntax error"
  fi
else
  log "WARNING: hooks/watch-stale.sh missing"
fi

# --- elan installer (direct-reference; setup never downloads Lean) ------------
echo "[elan] install-elan.sh (official elan, download-then-run; probe-only here)"
ELAN_SRC="$AGENTS_HOME/hooks/install-elan.sh"
if [ -f "$ELAN_SRC" ]; then
  chmod +x "$ELAN_SRC"
  if bash -n "$ELAN_SRC" 2>/dev/null; then
    log "ready   hooks/install-elan.sh"
  else
    log "WARNING: hooks/install-elan.sh has a syntax error"
  fi
else
  log "WARNING: hooks/install-elan.sh missing"
fi

# --- welcome walkthrough (interactive 8-page terminal overview) ---------------
echo "[welcome] welcome.js (interactive 8-page terminal walkthrough)"
WELCOME_SRC="$AGENTS_HOME/hooks/welcome.js"
if [ -f "$WELCOME_SRC" ]; then
  chmod +x "$WELCOME_SRC"
  if command -v node >/dev/null 2>&1; then
    if node "$WELCOME_SRC" --self-test >/dev/null 2>&1; then
      log "ready   hooks/welcome.js"
    else
      log "WARNING: hooks/welcome.js failed --self-test"
    fi
  else
    log "ready   hooks/welcome.js (node not on PATH — skip self-test)"
  fi
else
  log "WARNING: hooks/welcome.js missing"
fi

# --- boot dashboard autostart -----------------------------------------------
echo "[boot-dashboard] install XDG autostart (Wayland + X11)"
BD="$AGENTS_HOME/boot-dashboard"
if [ -d "$BD" ]; then
  chmod +x "$BD/dashboard.sh" "$BD/launch.sh" "$AGENTS_HOME/hooks/close-slip.sh" 2>/dev/null || true
  mkdir -p "$HOME/.config/autostart"
  DESK_SRC="$BD/agents-boot-status.desktop"
  DESK_DST="$HOME/.config/autostart/agents-boot-status.desktop"
  if [ -f "$DESK_SRC" ]; then
    # Rewrite Exec= to this machine's home (portable if user name differs)
    sed "s|^Exec=.*|Exec=$BD/launch.sh|" "$DESK_SRC" > "$DESK_DST"
    chmod 644 "$DESK_DST"
    log "autostart $DESK_DST"
    if command -v systemctl >/dev/null 2>&1; then
      if systemctl --user daemon-reload >/dev/null 2>&1; then
        log "reloaded user systemd generators"
      else
        log "note     no active user systemd manager; autostart applies next login"
      fi
    fi
  else
    log "WARNING: $DESK_SRC missing"
  fi
else
  log "WARNING: boot-dashboard/ missing — skip autostart"
fi

# --- 1config command: one entrypoint, linked into ~/.local/bin ----------------
echo "[1config] ~/.local/bin/1config"
CLI_SRC="$AGENTS_HOME/bin/1config"
CLI_DST="$HOME/.local/bin/1config"
if [ -f "$CLI_SRC" ]; then
  chmod +x "$CLI_SRC" "$AGENTS_HOME/uninstall.sh" 2>/dev/null || true
  mkdir -p "$HOME/.local/bin"
  if [ -L "$CLI_DST" ] && [ "$(readlink -f "$CLI_DST")" = "$(readlink -f "$CLI_SRC")" ]; then
    log "ok       $CLI_DST (already linked)"
  elif [ -e "$CLI_DST" ] && [ ! -L "$CLI_DST" ]; then
    log "WARN     $CLI_DST is a real file — left untouched"
  elif [ -L "$CLI_DST" ] && [ -e "$CLI_DST" ] && [ "$(basename "$(readlink -f "$CLI_DST")")" != 1config ]; then
    # A live link to something that is not a 1config entrypoint belongs to someone else.
    log "WARN     $CLI_DST links to $(readlink -f "$CLI_DST") — left untouched"
  else
    ln -sfn "$CLI_SRC" "$CLI_DST"
    log "linked   $CLI_DST"
  fi
else
  log "WARNING: bin/1config missing — copy ~/.agents fully"
fi

# --- omarchy plugin: 1config usage ------------------------------------------
echo "[omarchy-plugin] firstintegral.1config"
PLUGIN_SRC="$AGENTS_HOME/omarchy-plugin/firstintegral.1config"
PLUGIN_DST="$HOME/.config/omarchy/plugins/firstintegral.1config"
if [ -d "$HOME/.config/omarchy/plugins" ] && [ -f "$PLUGIN_SRC/manifest.json" ]; then
  # The directory below is removed and copied again. It must be the plugin's
  # own directory under a real home, and not a link to somewhere else.
  case "$HOME" in
    /?*) ;;
    *) die "HOME is not an absolute path: '$HOME'" ;;
  esac
  [ ! -L "$PLUGIN_DST" ] || die "refusing to replace $PLUGIN_DST: it is a symlink"
  chmod +x "$PLUGIN_SRC/bin/usage.py"
  rm -rf "$PLUGIN_DST"
  mkdir -p "$PLUGIN_DST"
  cp -a "$PLUGIN_SRC"/. "$PLUGIN_DST"/
  if command -v omarchy-plugin-validate >/dev/null 2>&1; then
    omarchy-plugin-validate "$PLUGIN_DST" || die "firstintegral.1config failed omarchy-plugin-validate"
  fi
  log "copied $PLUGIN_DST"
  # The bar edit is a text insert into a file the shell reads at every start.
  # hooks/bar-widget.py writes it only when the file parses before and after.
  python3 "$AGENTS_HOME/hooks/bar-widget.py" "$HOME/.config/omarchy/shell.json" "$BACKUP_DIR"
  if command -v omarchy-shell >/dev/null 2>&1; then
    if omarchy-shell shell rescanPlugins >/dev/null 2>&1; then
      log "shell rescanned plugins"
    else
      log "note     shell rescan skipped (shell not up)"
    fi
  fi
else
  log "no Omarchy plugins dir — skip firstintegral.1config"
fi

# --- inventory refresh (machine-local, gitignored) --------------------------
echo "[inventory] refresh inventory.local.md (not committed — versions differ per machine)"
INV_REFRESH="$UPD_SRC/refresh-inventory.py"
[ -f "$INV_REFRESH" ] || die "$INV_REFRESH missing"
AGENTS_HOME="$AGENTS_HOME" INVENTORY_MD="$AGENTS_HOME/inventory.local.md" \
  INVENTORY_SOURCE=setup python3 "$INV_REFRESH" \
  || die "inventory.local.md refresh failed"

# --- verify (full ecosystem check) ------------------------------------------
echo "[verify] running guards smoke + verify.sh"
"$GUARD_DIR/check-links.sh" || true
if [ -x "$MEM_GUARD_DIR/check-memory.sh" ]; then
  "$MEM_GUARD_DIR/check-memory.sh" || true
fi
python3 -c "import tomllib, os; tomllib.load(open(os.path.expanduser('$HOME/.grok/config.toml'), 'rb')); print('  config.toml: valid TOML')"

VERIFY="$AGENTS_HOME/verify.sh"
if [ -x "$VERIFY" ]; then
  if ! bash "$VERIFY"; then
    die "verify.sh reported FAIL"
  fi
else
  die "$VERIFY missing — ecosystem cannot be verified"
fi

# A run that replaced nothing leaves no backup directory behind, and the empty
# ones earlier runs left go too. rmdir only removes an empty directory.
rmdir "$BACKUP_DIR" 2>/dev/null || true
for _old in "$AGENTS_HOME"/backups/setup-*; do
  [ -d "$_old" ] && rmdir "$_old" 2>/dev/null || true
done
if [ -d "$BACKUP_DIR" ]; then
  echo "== done. replaced files were backed up to: $BACKUP_DIR =="
else
  echo "== done. nothing was replaced (no backup directory) =="
fi
echo "Rule: after ANY edit under $AGENTS_HOME → re-run this setup.sh (syncs installs + verify)."
# verify.sh already dropped the ecosystem row. This pass also drops a setup
# row left by an earlier fast-forward whose install has now succeeded.
if [ -x "$AGENTS_HOME/hooks/close-slip.sh" ]; then
  bash "$AGENTS_HOME/hooks/close-slip.sh" clear setup ecosystem \
    || echo "close-slip update failed" >&2
fi

# On a fresh machine's first interactive setup, launch the 8-page welcome walkthrough
# automatically as part of wiring the brain. Later setup.sh runs see the stamp and stay non-blocking.
WELCOME_STAMP="$HOME/.local/state/1config/welcome-shown"
if [ ! -f "$WELCOME_STAMP" ] && [ -x "$WELCOME_SRC" ] && command -v node >/dev/null 2>&1; then
  mkdir -p "$(dirname "$WELCOME_STAMP")"
  if [ -t 0 ] && [ -t 1 ] && [ "${SKIP_WELCOME:-0}" != 1 ]; then
    node "$WELCOME_SRC" || true
  fi
  date -Iseconds > "$WELCOME_STAMP" 2>/dev/null || touch "$WELCOME_STAMP"
fi
