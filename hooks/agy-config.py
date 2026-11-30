#!/usr/bin/env python3
"""agy-config.py — the two Antigravity CLI files that 1config writes.

    python3 ~/.agents/hooks/agy-config.py apply FILE --perms EFFECTIVE.json   # setup.sh step 5g
    python3 ~/.agents/hooks/agy-config.py check FILE --perms EFFECTIVE.json   # verify.sh
    python3 ~/.agents/hooks/agy-config.py rules --perms EFFECTIVE.json        # print what apply would write
    python3 ~/.agents/hooks/agy-config.py parse FILE                          # preflight: can a file be edited?

    python3 ~/.agents/hooks/agy-config.py manifest-apply  MANIFEST --canon AGENTS.md   # setup.sh step 1d
    python3 ~/.agents/hooks/agy-config.py manifest-check  MANIFEST --canon AGENTS.md   # verify.sh
    python3 ~/.agents/hooks/agy-config.py manifest-remove MANIFEST --canon AGENTS.md   # uninstall.sh

MANIFEST is ~/.gemini/config/rules.json, Antigravity's personal rules manifest.
manifest-apply makes it hold exactly one entry whose "path" is the canonical
AGENTS.md, and keeps every other entry and key. That entry is how Antigravity
loads the rules: as one rule under the file's own path. A link at
~/.gemini/AGENTS.md loads the same text as a second, "user_global" rule whenever
a session starts in $HOME, because ~/.agents/ is then also the workspace folder
and the two are not deduped (probe 2026-11-30: 20,064 prompt tokens with the
link, 15,323 with the manifest). manifest-check exits 1 unless that one entry is
there. manifest-remove takes it out again and deletes a manifest left empty.

FILE is ~/.gemini/antigravity-cli/settings.json. EFFECTIVE.json is what
hooks/effective-perms.py prints: permissions.json with the local.json overlay.

Rules. Antigravity writes a shell rule as `command(<words>)` and matches it word
by word as a prefix. `command(regex:<words>)` reads each word as an anchored
regular expression. There is no exact match. So:

    Bash(git status *)        -> command(git status)        the trailing * is the prefix
    Bash(mkfs*)               -> command(regex:mkfs.*)      a * inside a word needs regex
    Bash(dd if=* of=/dev/*)   -> command(regex:dd if=.* of=/dev/.*)
    Bash(git push)   ask/deny -> command(git push)          wider than exact: prompts or blocks more
    Bash(git branch) allow    -> not written                wider than exact: it would allow `git branch -D`

An exact allow rule reaches Antigravity only through a `Bash(X *)` rule beside it.
Rules that are not Bash(...) are Claude-only and are skipped, as for Grok.

Modes, from defaults.bash_without_prompt and defaults.edit_without_prompt:

    bash on            toolPermission "always-proceed", agentMode "accept-edits",
                       allowNonWorkspaceAccess true, no ask rules
    bash off, edit on  toolPermission "request-review", agentMode "accept-edits"
    both off           toolPermission "request-review", agentMode ""

agentMode is never "auto": that mode runs commands in a sandbox with no network,
which the other tools do not do. Every other key in the file is kept.

A key the file does not hold counts as its default, because the CLI saves only
values that differ from the default. `check` prints one tab-separated line per
finding, in the form verify.sh already reads for the other tools, and exits 1
on drift. A file that is not a JSON object is exit 1 and is never rewritten.

Exit 0 done, or nothing to do · 1 drift, or the file cannot be edited · 2 usage.
"""
import argparse
import json
import os
import pathlib
import re
import sys

TOOL = "antigravity"
BUCKETS = ("allow", "ask", "deny")
# What the CLI assumes for a key that is not in the file (CLI reference, 1.5.20).
DEFAULTS = {"toolPermission": "request-review", "agentMode": "auto", "allowNonWorkspaceAccess": False}
_REGEX_SPECIAL = set("\\.+?()|[]{}^$")


def fail(msg, code=1):
    print(f"agy-config: {msg}", file=sys.stderr)
    sys.exit(code)


def _word_regex(word):
    return "".join(".*" if c == "*" else ("\\" + c if c in _REGEX_SPECIAL else c) for c in word)


def translate(rule, bucket):
    """One canonical rule as an Antigravity rule, or None when it has no safe form there."""
    m = re.fullmatch(r"Bash\((.*)\)", rule)
    if not m:
        return None
    words = m.group(1).split()
    prefix = bool(words) and words[-1] == "*"
    if prefix:
        words = words[:-1]
    if not words:
        return None  # Bash(*) and Bash(): the mode is the catch-all, not a rule
    if bucket == "allow" and not prefix:
        return None  # an exact allow would become a prefix allow
    if any("*" in w for w in words):
        return "command(regex:" + " ".join(_word_regex(w) for w in words) + ")"
    return "command(" + " ".join(words) + ")"


def wanted(src):
    """The three lists and the three mode keys this policy asks for."""
    defaults = src.get("defaults", {})
    bash_on = bool(defaults.get("bash_without_prompt"))
    edit_on = bool(defaults.get("edit_without_prompt"))
    rules = {}
    for bucket in BUCKETS:
        out = []
        # Autonomy on: an ask rule still prompts under always-proceed, so none is written.
        if not (bucket == "ask" and bash_on):
            for rule in src.get("permissions", {}).get(bucket, []):
                t = translate(rule, bucket)
                if t and t not in out:
                    out.append(t)
        rules[bucket] = out
    modes = {
        "toolPermission": "always-proceed" if bash_on else "request-review",
        "agentMode": "accept-edits" if (bash_on or edit_on) else "",
        "allowNonWorkspaceAccess": bash_on,
    }
    return rules, modes


def load(path):
    if not path.exists():
        return {}
    try:
        cfg = json.loads(path.read_text(encoding="utf-8-sig"))
    except ValueError as e:
        fail(f"{path} is not valid JSON ({e}). Fix it or move it away; nothing was written.")
    if not isinstance(cfg, dict):
        fail(f"{path} must hold one JSON object; nothing was written.")
    return cfg


def current(cfg):
    perms = cfg.get("permissions")
    perms = perms if isinstance(perms, dict) else {}
    rules = {b: perms.get(b) if isinstance(perms.get(b), list) else [] for b in BUCKETS}
    modes = {k: cfg.get(k, d) for k, d in DEFAULTS.items()}
    return rules, modes


def manifest(mode, path, canon):
    """The personal rules manifest: one entry for the canonical rules file."""
    cfg = load(path)
    entries = cfg.get("entries", [])
    if not isinstance(entries, list):
        fail(f'{path}: "entries" must be a list; nothing was written.')
    ours = [e for e in entries if isinstance(e, dict) and e.get("path") == canon]
    rest = [e for e in entries if not (isinstance(e, dict) and e.get("path") == canon)]
    plain = len(ours) == 1 and ours[0] == {"path": canon}
    if mode == "manifest-check":
        if plain:
            return 0
        print(f'{path}: no single plain entry {{"path": "{canon}"}}' if path.is_file() else f"{path} is missing")
        return 1
    if mode == "manifest-apply":
        if plain:
            print("  ok       antigravity rules manifest already names the canonical file")
            return 0
        cfg["entries"] = rest + [{"path": canon}]
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(cfg, indent=2) + "\n")
        print(f"  wrote    {path} (one entry: {canon})")
        return 0
    if not ours:
        return 0
    if rest:
        cfg["entries"] = rest
    else:
        cfg.pop("entries", None)
    if cfg:
        path.write_text(json.dumps(cfg, indent=2) + "\n")
    else:
        path.unlink()
    return 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("mode", choices=["apply", "check", "rules", "parse",
                                     "manifest-apply", "manifest-check", "manifest-remove"])
    ap.add_argument("file", nargs="?")
    ap.add_argument("--perms")
    ap.add_argument("--canon")
    args = ap.parse_args()
    if args.mode != "rules" and not args.file:
        fail("every mode but rules needs a file path", 2)
    if args.mode == "parse":
        load(pathlib.Path(args.file))  # exits 1, with the reason, on a file apply would refuse
        return 0
    if args.mode.startswith("manifest-"):
        if not args.canon:
            fail("the manifest modes need --canon", 2)
        return manifest(args.mode, pathlib.Path(args.file), str(pathlib.Path(args.canon).resolve()))
    if not args.perms:
        fail("apply, check, and rules need --perms", 2)

    try:
        src = json.loads(pathlib.Path(args.perms).read_text())
    except (OSError, ValueError) as e:
        fail(f"cannot read the policy {args.perms} ({e})", 2)
    want_rules, want_modes = wanted(src)

    if args.mode == "rules":
        print(json.dumps({"permissions": want_rules, **want_modes}, indent=2))
        return 0

    path = pathlib.Path(args.file)
    total = sum(len(v) for v in want_rules.values())

    if args.mode == "check":
        if not path.is_file():
            print(f"SKIP\t{TOOL}\t-\tno {path.name}")
            return 0
        got_rules, got_modes = current(load(path))
        drift = [b for b in BUCKETS if got_rules[b] != want_rules[b]]
        print(f"{'MISS' if drift else 'OK'}\t{TOOL}\t{0 if drift else total}/{total}\t{drift[0] if drift else ''}")
        rc = 1 if drift else 0
        for key, want in want_modes.items():
            got = got_modes[key]
            if got == want:
                print(f"MODEOK\t{TOOL}-{key}\t{json.dumps(got)}\t")
            else:
                print(f"MODEMISS\t{TOOL}-{key}\t{json.dumps(got)}\t{json.dumps(want)}")
                rc = 1
        return rc

    cfg = load(path)
    got_rules, got_modes = current(cfg)
    changed = [b for b in BUCKETS if got_rules[b] != want_rules[b]]
    mode_changed = [k for k in want_modes if got_modes[k] != want_modes[k]]
    if not changed and not mode_changed:
        print("  ok       antigravity permissions already in sync")
        return 0
    perms = cfg.get("permissions")
    if not isinstance(perms, dict):
        perms = cfg["permissions"] = {}
    for bucket in BUCKETS:
        perms[bucket] = want_rules[bucket]
    cfg.update(want_modes)
    new = not path.exists()
    path.parent.mkdir(parents=True, exist_ok=True)
    if new:
        # The CLI keeps this file private (0600); a file made here starts the same way.
        os.close(os.open(path, os.O_WRONLY | os.O_CREAT, 0o600))
    path.write_text(json.dumps(cfg, indent=2) + "\n")
    bits = []
    if changed:
        bits.append("replaced " + ", ".join(changed) + f" ({total} rule(s))")
    bits += [f"{k}={json.dumps(want_modes[k])}" for k in mode_changed]
    print("  merged   " + ", ".join(bits))
    return 0


if __name__ == "__main__":
    sys.exit(main())
