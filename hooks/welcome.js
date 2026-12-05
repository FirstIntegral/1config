#!/usr/bin/env node
// hooks/welcome.js — interactive 8-page first-install / overview walkthrough for 1config.
//
// Usage:
//   node ~/.agents/hooks/welcome.js            # interactive terminal walkthrough
//   node ~/.agents/hooks/welcome.js --self-test # non-interactive width & content check
const readline = require('readline');

const ESC = '\x1b[';
const ANSI = {
  reset: `${ESC}0m`,
  bold: `${ESC}1m`,
  dim: `${ESC}2m`,
  hideCursor: `${ESC}?25l`,
  showCursor: `${ESC}?25h`,
  clearScreen: `${ESC}2J${ESC}H`,
  cyan: `${ESC}38;5;75m`,
  brightCyan: `${ESC}38;5;117m`,
  emerald: `${ESC}38;5;78m`,
  amber: `${ESC}38;5;214m`,
  violet: `${ESC}38;5;140m`,
  white: `${ESC}38;5;255m`,
  slate: `${ESC}38;5;250m`,
  muted: `${ESC}38;5;242m`,
  darkGray: `${ESC}38;5;238m`,
  bgBadge: `${ESC}48;5;236m`,
};

function visibleLength(str) {
  return str.replace(/\x1b\[[0-9;?]*[a-zA-Z]/g, '').length;
}

function truncateVisible(str, maxVisible) {
  if (maxVisible <= 0) return '';
  if (visibleLength(str) <= maxVisible) return str;
  const regex = /(\x1b\[[0-9;?]*[a-zA-Z])|([^\x1b]+)/g;
  let result = '';
  let count = 0;
  let match;
  while ((match = regex.exec(str)) !== null) {
    if (match[1]) {
      result += match[1];
    } else if (match[2]) {
      const remaining = maxVisible - count;
      if (remaining <= 0) break;
      const chunk = match[2].slice(0, remaining);
      result += chunk;
      count += chunk.length;
    }
  }
  return result + ANSI.reset;
}

function padVisible(str, width) {
  const clipped = truncateVisible(str, width);
  const len = visibleLength(clipped);
  return len >= width ? clipped : clipped + ' '.repeat(width - len);
}

const BOX = { tl: '┌', tr: '┐', bl: '└', br: '┘', h: '─', v: '│', ml: '├', mr: '┤' };

function drawTopBorder(width, title = '', borderColor = ANSI.cyan) {
  const inner = width - 2;
  if (!title) return `${borderColor}${BOX.tl}${BOX.h.repeat(inner)}${BOX.tr}${ANSI.reset}`;
  const leftBars = 2;
  const maxTitleVis = Math.max(4, inner - leftBars - 2);
  const clippedTitle = truncateVisible(title, maxTitleVis - 2);
  const titleFormatted = ` ${clippedTitle} `;
  const titleLen = visibleLength(titleFormatted);
  const rightBars = Math.max(0, inner - leftBars - titleLen);
  return `${borderColor}${BOX.tl}${BOX.h.repeat(leftBars)}${ANSI.reset}${titleFormatted}${borderColor}${BOX.h.repeat(rightBars)}${BOX.tr}${ANSI.reset}`;
}

function drawDivider(width, borderColor = ANSI.cyan) {
  return `${borderColor}${BOX.ml}${BOX.h.repeat(width - 2)}${BOX.mr}${ANSI.reset}`;
}

function drawBottomBorder(width, footer = '', borderColor = ANSI.cyan) {
  const inner = width - 2;
  if (!footer) return `${borderColor}${BOX.bl}${BOX.h.repeat(inner)}${BOX.br}${ANSI.reset}`;
  const rightBars = 2;
  const maxFooterVis = Math.max(4, inner - rightBars - 2);
  const clippedFooter = truncateVisible(footer, maxFooterVis - 2);
  const footerFormatted = ` ${clippedFooter} `;
  const footerLen = visibleLength(footerFormatted);
  const leftBars = Math.max(0, inner - rightBars - footerLen);
  return `${borderColor}${BOX.bl}${BOX.h.repeat(leftBars)}${ANSI.reset}${footerFormatted}${borderColor}${BOX.h.repeat(rightBars)}${BOX.br}${ANSI.reset}`;
}

function drawBoxRow(content, width, borderColor = ANSI.cyan, padding = 2) {
  const inner = width - 2;
  const padStr = ' '.repeat(padding);
  const usable = inner - padding * 2;
  return `${borderColor}${BOX.v}${ANSI.reset}${padStr}${padVisible(content, usable)}${padStr}${borderColor}${BOX.v}${ANSI.reset}`;
}

function wrapText(text, maxWidth) {
  const words = text.split(' ');
  const lines = [];
  let current = '';
  for (const word of words) {
    if (!current) current = word;
    else if (current.length + 1 + word.length <= maxWidth) current += ' ' + word;
    else {
      lines.push(current);
      current = word;
    }
  }
  if (current) lines.push(current);
  return lines;
}

function formatSnippetItems(items, usableInnerWidth, keyColor) {
  const maxKeyLen = items.reduce((max, it) => Math.max(max, it.key.length), 0);
  const sep = ' -> ';
  const prefixWidth = maxKeyLen + sep.length;
  const valWidth = Math.max(20, usableInnerWidth - prefixWidth);
  const out = [];

  for (const item of items) {
    const cleanVal = item.val.replace(/^\s*->\s*/, '');
    const keyPadded = item.key.padEnd(maxKeyLen, ' ');
    const wrappedVal = wrapText(cleanVal, valWidth);
    wrappedVal.forEach((vLine, idx) => {
      if (idx === 0) {
        out.push(`${keyColor}${keyPadded}${ANSI.reset}${ANSI.muted}${sep}${ANSI.reset}${ANSI.slate}${vLine}${ANSI.reset}`);
      } else {
        out.push(`${' '.repeat(prefixWidth)}${ANSI.slate}${vLine}${ANSI.reset}`);
      }
    });
  }
  return out;
}

const PAGES = [
  {
    id: 'welcome',
    badge: 'PAGE 1 OF 8  |  WELCOME & TOOL PARITY',
    title: 'Welcome to 1config.',
    subtitle: 'Canonical AI-terminal brain at ~/.agents/ for Claude Code, Grok, OpenCode, Cursor Code, and Antigravity CLI.',
    borderColor: ANSI.cyan,
    accentColor: ANSI.brightCyan,
    sentences: [
      'Welcome to 1config.',
      '1config is a single canonical brain at ~/.agents/ that unifies Claude Code, Grok, OpenCode, Cursor Code, and Antigravity CLI under one rules file, one permission policy, and one setup script.',
      'Running setup.sh symlinks ~/.agents/AGENTS.md into every tool\'s expected global path (plus generates ~/.cursor/rules/1config.mdc with alwaysApply: true, and names the file in Antigravity\'s rules manifest) and fans out permissions.json into their respective configs.',
      'Tool parity is a hard rule: a feature that works in one tool and not the others is treated as a bug, and verify.sh checks all five tools on every run.',
      'Look before you install: setup.sh stops at a preflight, before any write, when signing or the fork is not ready, and --dry-run prints the diff of every tool config and changes nothing. A new fork runs 1config fork-init once to name its owner. uninstall.sh prints a removal plan and removes only with --yes. The 1config command in ~/.local/bin runs the same scripts (1config status, 1config verify, 1config sync).',
      'Skills split into three homes: 13 tracked process skills in ~/.agents/skills/ (five from obra/superpowers, security-audit from Cloudflare, writing-for-agents, grilling, and tdd from mattpocock, migration from JuliusBrussee, research-paper-writing, research-loop for OpenResearch experiments, and explain-thing for 80% STE briefs, linked into Claude via setup.sh 1b), gitignored machine-local skills (omarchy, vigil, diagnose-crash), and design skills in ~/Projects/skills/. Grilling loads only when the user says grill. research-paper-writing loads only inside writepaper_project, for prose and claims.',
    ],
    snippetTitle: 'Canonical fan-out (~/.agents/)',
    snippetItems: [
      { key: 'AGENTS.md', val: '~/.claude/CLAUDE.md, ~/.grok/AGENTS.md, ~/.config/opencode/AGENTS.md, ~/.cursor/AGENTS.md, Antigravity rules.json' },
      { key: 'permissions.json', val: 'Claude settings.json, Grok config.toml, OpenCode opencode.jsonc, Antigravity settings.json' },
      { key: 'sync.sh', val: 'Fetch and signer gate, person gate on trust files, setup.sh + verify.sh, secret scan, signed commit, push' },
      { key: '1config <cmd>', val: 'fork-init, setup --preflight, setup --dry-run, verify, sync, status, uninstall' },
    ],
  },
  {
    id: 'agents-md',
    badge: 'PAGE 2 OF 8  |  GLOBAL VS LOCAL AGENTS.MD',
    title: 'Two-Tier AGENTS.md, Self-Healing Memory & Kept Out',
    subtitle: 'Global rules, project ADRs, disabled tool memory stores, stray rules files, and Kept Out boundaries.',
    borderColor: ANSI.violet,
    accentColor: ANSI.violet,
    sentences: [
      'Global ~/.agents/AGENTS.md is what every session loads: the hard rules and one table of triggers, about 17 KB, capped at 24 KB by verify.sh. Each trigger body is a file under ~/.agents/playbooks/ that the agent reads when that trigger fires.',
      'Each repository has its own <repo>/AGENTS.md for project conventions and docs/DECISIONS.md for architecture decisions enforced by single-active Policy keys (superseded entries carry superseded-by).',
      'Project CLAUDE.md files are forbidden because they hide AGENTS.md from Claude Code 2.1.277+ native loading; hooks/load-project-agents.sh checks version, instruction mode, and parent suppressors so AGENTS.md (capped at 20KB) is never double-injected into context.',
      'Tool-internal memory stores (~/.grok/memory and Claude topic files) are disabled and wiped by the daily guards (a systemd user timer, or cron where no user manager runs) that stage residue into PENDING.md; if a tool replaces a rules symlink with its own file, the guard keeps that file under backups/strays, restores the link, and flags it for you; no script or model merges it into the rules.',
      'Kept out by design: no SOUL.md/USER.md/IDENTITY.md split (Caveman mode is the voice), no agent-readable daily diary (session_compact.md is the handoff), and no personal mail/calendar heartbeat.',
    ],
    snippetTitle: 'Repo-aware rules & Kept Out boundaries',
    snippetItems: [
      { key: 'Sites (~/Projects/sites/*)', val: 'AGENTS.md is gitignored so agent rules stay private; docs/DECISIONS.md is committed' },
      { key: 'Forks (fork-parents.txt)', val: 'Notes go in .git/info/exclude (never upstream .gitignore); checkpoint exits 14 before push' },
      { key: 'Kept out of 1config', val: 'No SOUL.md/USER.md/IDENTITY.md, no agent-readable daily diary, no mail/calendar heartbeat' },
    ],
  },
  {
    id: 'sessions',
    badge: 'PAGE 3 OF 8  |  COMPACT & NOTES SYNC',
    title: 'Session Compact & Cross-Machine Notes',
    subtitle: 'One handoff file, cumulative model tracking, and 3-way offline note merging.',
    borderColor: ANSI.emerald,
    accentColor: ANSI.emerald,
    sentences: [
      'Every project keeps one gitignored handoff file, session_compact.md. 1config does not create or collect session_transcript.md.',
      'An old session_transcript.md stays on disk. Agents do not open it. notes-sync.sh does not copy it, and a notes.allow line for it is blocked. hooks/rule-oracles.sh still fails if a hook reads it.',
      'session_compact.md starts with How things are (one sentence) and Left to do (the full list). continue_project also speaks Replies, every maintainer comment not marked heard, and Since last time, every change the fetch found.',
      'Untracked project files (plus optional paths in notes.allow, excluding secrets/.env/keys and session_transcript.md) sync across machines through a private machine-notes repo (NOTES_REMOTE) keyed by lowercase host/owner/repo. setup.sh and login clone it; a pull or checkpoint retries if the clone is still missing.',
      'When two machines edit session_compact.md offline, notes-sync.sh keeps both copies under notes-sync-merge without an LLM call so neither machine\'s open items are lost.',
    ],
    snippetTitle: 'Session file contract & notes-sync.sh',
    snippetItems: [
      { key: 'session_compact.md', val: 'Top is How things are and Left to do. Continue also speaks Replies and Since last time' },
      { key: 'session_transcript.md', val: 'Retired. Old files stay. Do not read, create, or sync. rule-oracles.sh still blocks hook reads' },
      { key: 'hooks/notes-sync.sh', val: 'NOTES_REMOTE clone via setup.sh and login; push retries; merges offline edits' },
    ],
  },
  {
    id: 'triggers',
    badge: 'PAGE 4 OF 8  |  TRIGGERS & DETERMINISTIC CHECKPOINTS',
    title: 'Project Lifecycle Triggers & Checkpoint Gates',
    subtitle: 'create_project, continue_project, checkpoint_project, and global_brain_update.',
    borderColor: ANSI.amber,
    accentColor: ANSI.amber,
    sentences: [
      'create_project <name> scaffolds ~/Projects/<name> from project-template/ (verified by hooks/rule-oracles.sh) and never runs git init or creates a remote.',
      'continue_project <path> checks residue flags, pulls notes, reads the session files, fetches GitHub issues, pull requests, and maintainer replies, then speaks How things are, every Left to do line, every Replies line not marked heard, and every Since last time change.',
      'checkpoint_project rewrites the status card at the top of session_compact.md, backfills docs/DECISIONS.md, runs hooks/checkpoint.sh, then speaks that same card.',
      'checkpoint.sh fetches the push remote, takes commits this checkout lacks with git merge (fast-forward when it can), then commits and pushes. Exit codes are 0, 3, and 10 through 24. A merge conflict exits 24 and pushes nothing. Failed pushes never rebase or force-push.',
      'global_brain_update targets ~/.agents/ itself: an agent edits it only on the user\'s ask, from a clean and current tree, and runs setup.sh and sync.sh in the same turn, plus regenerating setup-infographic.svg if architecture flows changed and evaluating whether hooks/welcome.js should mention the change.',
    ],
    snippetTitle: 'hooks/checkpoint.sh exit gates',
    snippetItems: [
      { key: 'Exit 0 / 3 / 24', val: 'Pushed or fast-forwarded / already current after fetch / merge conflict, aborted' },
      { key: 'Exit 12 / 14 / 15', val: 'Committed locally: no remote (12) or push owner not on BRAIN_REMOTE (14). Tracked notes on a fork (15)' },
      { key: 'Exit 20 / 22 / 23', val: 'Refused: session files, explain/, a secret or oversized file (20), target is ~/.agents (22), or notes conflict (23)' },
    ],
  },
  {
    id: 'paper-writing',
    badge: 'PAGE 5 OF 8  |  PAPER WRITING & DIGIT-REFUSE',
    title: 'Publication-Grade LaTeX Papers & Digit-Refuse',
    subtitle: 'writepaper_project, zero external bibliography, and mechanical anti-hallucination checks.',
    borderColor: ANSI.cyan,
    accentColor: ANSI.brightCyan,
    sentences: [
      'writepaper_project scaffolds docs/paper/ from paper-template/ and compiles a full research paper via latexmk using texlive-full / texlive-meta (booktabs, pgfplots/TikZ, algorithm2e, siunitx) or tectonic.',
      'Author name and email are pulled directly from git config user.name and user.email; if either is empty, the agent stops and asks rather than inventing a name.',
      'Papers are strictly self-contained with zero references: \\cite, refs.bib, DOIs, and arXiv IDs are banned, so prior art and derivations must be written out in plain prose and math.',
      'After latexmk, build.sh runs hooks/digit-refuse.py: it unfolds \\frac{a}{b} -> a/b, macros (6 passes), and \\input files, classifies every char into prose/table/caption/mask, and requires every prose measurement token (fractions, decimals, %, scientific, 13--2, 3+ digit ints; skipping years and 02-23-20174 IDs) to match a table or caption character-for-character (plus pdftotext check for digit-refuse.deny; --fuzzy/--near/--llm exit 2).',
      'Once docs/paper/ exists, it is part of the definition of done: any change to an algorithm, theorem, setup, or measured metric requires rebuilding the paper in the same turn (unmeasured numbers stay \\TODO{measure: ...} under Gaps).',
    ],
    snippetTitle: 'Paper verification rules (docs/paper/build.sh)',
    snippetItems: [
      { key: 'No references', val: 'Zero \\cite or refs.bib allowed; all derivations and assumptions stated inline' },
      { key: 'digit-refuse.py', val: 'Unfolds \\frac & macros; prose measurement tokens must match table/caption char-for-char (--fuzzy exits 2)' },
      { key: 'Living artifact', val: 'Scientifically relevant code or metric edits must update and rebuild main.pdf same-turn' },
    ],
  },
  {
    id: 'math-lean',
    badge: 'PAGE 6 OF 8  |  MATH FORMALIZATION & LEAN 4',
    title: 'Lean 4 Theorem Mirror & Kernel Verification',
    subtitle: 'Pinned lean-toolchain, 1:1 theorem mapping, sorryAx auditing, and statement fidelity.',
    borderColor: ANSI.violet,
    accentColor: ANSI.violet,
    sentences: [
      'Every new writepaper_project scaffold includes docs/paper/lean/ pinned to an exact leanprover/lean4:vX.Y.Z release in lean-toolchain (never stable or nightly).',
      'Lean 4 runs in user-space (~/.elan/bin/lean and lake) installed via hooks/install-elan.sh without root or curl-pipe-sh.',
      'LaTeX theorem labels map 1:1 to Lean declarations (for example, \\label{thm:foo} maps to thm_foo), and build.sh runs lake build automatically after latexmk.',
      'A theorem only counts as kernel-checked when its Lean declaration passes lake build with zero sorryAx in its axiom audit; unproved statements stay sorry and are listed under Gaps.',
      'To prevent Lean from proving a trivially different claim than the paper, statements are written in Lean first and quoted in LaTeX, or decomposed into a committed parts list and script-diffed (Mathlib is opt-in via lake exe cache get).',
    ],
    snippetTitle: 'Lean 4 verification pipeline (docs/paper/lean/)',
    snippetItems: [
      { key: '1:1 Mapping', val: '\\label{thm:foo} <-> thm_foo in Lean (reports n/m kernel-checked statements)' },
      { key: 'Axiom Audit', val: 'Checks compiled declarations for sorryAx; unproved claims go to Gaps list' },
      { key: 'Statement Fidelity', val: 'Flags statement-fidelity unmeasured in Gaps until mechanical LaTeX-to-Lean xwalk passes' },
    ],
  },
  {
    id: 'omarchy-plugin',
    badge: 'PAGE 7 OF 8  |  OMARCHY DESKTOP PLUGIN, DOTS & HUD',
    title: 'Omarchy Bar Plugin (firstintegral.1config), Dots & Brain HUD',
    subtitle: 'Ring mark bar widget, 18-tile Vitals board, Fix-with-Grok, local Spend ledger, and omarchy-dots.',
    borderColor: ANSI.emerald,
    accentColor: ANSI.emerald,
    sentences: [
      'On Omarchy machines, setup.sh installs omarchy-plugin/firstintegral.1config/ into ~/.config/omarchy/plugins/ and registers the ring mark icon on the right side of the bar (paired with FirstIntegral/omarchy-dots and the Vigil rm-root guard plugin).',
      'Clicking the ring icon opens a 760x820 Brain HUD anchored under the bar, starting on the Vitals page (key v) with the Spend page one key away (key s).',
      'The Vitals board runs 18 live local checks: checkout files, clean worktree, BRAIN_REMOTE match, HEAD vs origin/main, 4 rules symlinks, permissions, hooks, scaffolds, boot slip, both guards, autostart, machine-notes, 4 CLIs, TeX, Lean, GPG signing, and plugin sync.',
      'Any failed vital turns the verdict to fault and pulses the bar dot; clicking a fault tile opens its detail lines, and pressing f (or Fix with Claude) launches a terminal running claude in ~/.agents pre-loaded with those exact fault lines.',
      'The Spend view (usage.py) does precision local token & cost accounting: sums OpenCode SQLite step-finish parts (input+output+reasoning+cache.read+cache.write + $ cost, avoiding session-table double-counting), sums 4 Claude token buckets, keeps Grok creditUsagePercent on 0-100 (so 1.0% never rescales to 100%), and base32-decodes Grok Bot .blob stems while dropping slices whose nextResetMs passed during hibernation.',
    ],
    snippetTitle: 'Omarchy HUD controls (firstintegral.1config)',
    snippetItems: [
      { key: '[v / f] Vitals & Fix', val: '18 live machine & brain health checks; [f] launches Grok in ~/.agents to fix faults' },
      { key: '[s] Spend (usage.py)', val: 'OpenCode step-finish SQLite tokens+$, Claude 4-bucket sum, Grok 0-100%, Grok Bot base32 + hibernation guard' },
      { key: '[r / l / q / m] Keys', val: '[r] Re-read & refresh all   [l] Limits   [q] Quiet tools   [m] Model rows' },
    ],
  },
  {
    id: 'under-the-hood',
    badge: 'PAGE 8 OF 8  |  AUTONOMY, GPG, UPDATER, STALENESS & HERDS',
    title: 'Autonomy, Headless GPG, Boot Updater, Staleness Watch & Herds',
    subtitle: 'Red lines, loopback GPG, CLI updater, watch-stale.sh, preview servers, Caveman & Herd Boards.',
    borderColor: ANSI.amber,
    accentColor: ANSI.amber,
    sentences: [
      '1config enables bash_without_prompt and edit_without_prompt by default (reversible via gitignored local.json) with a PreToolUse heredoc-rewrite.py hook for Claude, while Red Lines (destructive acts or anything leaving the machine) still wait for an explicit yes.',
      'Never post a GitHub reply until the user approves the draft shown in the chat. A draft is not a yes.',
      'Every commit is GPG-signed with no AI co-author line. git calls gpg itself: nothing stores or types a passphrase, so an agent can sign only with a key that needs no prompt. hooks/gpg-sign-check.sh says whether this machine can.',
      'updater/ (boot-check.sh, update-apps.sh, on-resume.sh, system-sleep-shim.sh, refresh-inventory.py) upgrades grok/claude/opencode at login and suspend-resume (skipping mise-managed shims) and writes live versions to gitignored inventory.local.md.',
      'Detached jobs must be armed same-turn with watch-stale.sh <pid> <log> (cries STALE only when both log growth and /proc/<pid>/stat fields 14-17, summed over the pid and its children, use <1s CPU across 10m; idle preview servers are excluded), while Caveman mode stays always on (full).',
      'Caveman keeps not, never, no, and only, caps each sentence at 20 words, and quotes code, paths, and errors exactly.',
      'explain_thing writes gitignored explain/brief.md and explain/diagram.svg in 80% STE. HTML is explain/page.html only when you ask. Caveman stays the chat voice.',
      'End each reply with what was skipped or not checked. A shortcut comment names its limit and when to upgrade. That is not a second voice mode.',
      'Nothing token-shaped leaves: hooks/secret-scan.sh runs before every brain commit and every checkpoint, CI runs verify.sh --repo on every pull request, and SECURITY.md holds the threat model.',
      'At login, boot-dashboard unlocks GPG first, fast-forwards ~/.agents only over commits signed by a key in BRAIN_SIGNERS (running setup.sh if pulled), clones machine-notes when that checkout is missing, syncs omarchy-dots, and writes close-slip.txt (cleared incrementally by close-slip.sh); for multi-agent work, Herd Boards coordinate waves on a flock-locked wall where every post ends with a fixed parseable vote token.',
    ],
    snippetTitle: 'Under-the-hood hooks & daemons (~/.agents/)',
    snippetItems: [
      { key: 'gpg-sign-check.sh', val: 'Exit 0 signs with no prompt, 1 the key needs its passphrase, 3 no key; signing is never bypassed' },
      { key: 'updater/ + inventory.local', val: 'Login & suspend-resume CLI updater; writes live versions to gitignored inventory.local.md' },
      { key: 'verify-incoming / secret-scan', val: 'Login pull takes BRAIN_SIGNERS-signed commits only; a token shape stops a commit' },
      { key: 'watch-stale.sh / Herd wall', val: '10m dual-signal (log + CPU) job monitor; flock-locked multi-wave wall for agent herds' },
      { key: 'explain_thing', val: '80% STE brief + SVG in gitignored explain/. HTML only when asked' },
    ],
  },
];

function renderHeader(width, pageIndex, totalPages) {
  const pager = PAGES.map((p, i) => {
    const num = `${i + 1}`;
    if (i < pageIndex) return `${ANSI.emerald}[${num}]${ANSI.reset}`;
    if (i === pageIndex) return `${ANSI.bold}${ANSI.brightCyan}[${num}/${totalPages} ${p.id}]${ANSI.reset}`;
    return `${ANSI.muted}[${num}]${ANSI.reset}`;
  }).join(' ');

  return [
    drawTopBorder(width, `${ANSI.bold}${ANSI.white}1config${ANSI.reset} ${ANSI.muted}| Page ${pageIndex + 1} of ${totalPages}${ANSI.reset}`, ANSI.darkGray),
    drawBoxRow(`${ANSI.bold}${ANSI.white}Welcome to 1config.${ANSI.reset}  ${ANSI.muted}|${ANSI.reset}  ${pager}`, width, ANSI.darkGray),
    drawBottomBorder(width, `${ANSI.muted}[<- / ->] Navigate Pages   [q] End Walkthrough${ANSI.reset}`, ANSI.darkGray),
  ].join('\n');
}

function renderControlFooterBox(width, pageIndex, totalPages, isAnimating) {
  const prevLabel = pageIndex > 0
    ? `${ANSI.brightCyan}[<- Left]${ANSI.reset} ${ANSI.slate}Page ${pageIndex}${ANSI.reset}`
    : `${ANSI.muted}[<- Left] --${ANSI.reset}`;

  const nextLabel = isAnimating
    ? `${ANSI.amber}[Right ->]${ANSI.reset} ${ANSI.white}Finish page${ANSI.reset}`
    : pageIndex < totalPages - 1
      ? `${ANSI.brightCyan}[Right ->]${ANSI.reset} ${ANSI.slate}Page ${pageIndex + 2}${ANSI.reset}`
      : `${ANSI.emerald}[Right -> / Enter]${ANSI.reset} ${ANSI.white}Finish & Exit${ANSI.reset}`;

  const midLabel = `${ANSI.muted}[R] Replay  [1-${totalPages}] Jump${ANSI.reset}`;
  const quitLabel = `${ANSI.muted}[Q / Esc] End${ANSI.reset}`;

  const row = `${prevLabel}  ${ANSI.muted}|${ANSI.reset}  ${nextLabel}  ${ANSI.muted}|${ANSI.reset}  ${midLabel}  ${ANSI.muted}|${ANSI.reset}  ${quitLabel}`;
  return [
    drawTopBorder(width, `${ANSI.muted}Controls (Page ${pageIndex + 1} of ${totalPages})${ANSI.reset}`, ANSI.darkGray),
    drawBoxRow(row, width, ANSI.darkGray),
    drawBottomBorder(width, '', ANSI.darkGray),
  ].join('\n');
}

let activeKeyResolver = null;
let queuedAction = null;

function setupKeyboardListener() {
  if (!process.stdin.isTTY) return;
  readline.emitKeypressEvents(process.stdin);
  process.stdin.setRawMode(true);
  process.stdin.resume();

  process.stdin.on('keypress', (str, key) => {
    if (!key) return;
    if (key.ctrl && key.name === 'c') {
      process.stdout.write(ANSI.showCursor + '\n');
      process.exit(0);
    }

    let action = null;
    if (key.name === 'right' || key.name === 'l' || key.name === 'n' || key.name === 'return' || key.name === 'enter' || key.name === 'space') {
      action = 'right_or_finish';
    } else if (key.name === 'left' || key.name === 'h' || key.name === 'b') {
      action = 'prev';
    } else if (key.name === 'r') {
      action = 'replay';
    } else if (key.name === 'q' || key.name === 'escape') {
      action = 'quit';
    } else if (str && str >= '1' && str <= String(PAGES.length)) {
      action = `jump:${parseInt(str, 10) - 1}`;
    }

    if (action) {
      if (activeKeyResolver) {
        const resolve = activeKeyResolver;
        activeKeyResolver = null;
        resolve(action);
      } else {
        queuedAction = action;
      }
    }
  });
}

function sleepInterruptible(ms) {
  if (queuedAction) {
    const act = queuedAction;
    queuedAction = null;
    return Promise.resolve(act);
  }
  return new Promise((resolve) => {
    const timer = setTimeout(() => {
      if (activeKeyResolver === onKey) activeKeyResolver = null;
      resolve(null);
    }, ms);
    const onKey = (action) => {
      clearTimeout(timer);
      resolve(action);
    };
    activeKeyResolver = onKey;
  });
}

function waitForNavigationAction() {
  if (!process.stdin.isTTY) return Promise.resolve('right_or_finish');
  if (queuedAction) {
    const act = queuedAction;
    queuedAction = null;
    return Promise.resolve(act);
  }
  return new Promise((resolve) => {
    activeKeyResolver = (action) => {
      activeKeyResolver = null;
      resolve(action);
    };
  });
}

function buildStaticPageLines(page, pageIndex, totalPages, width) {
  const bColor = page.borderColor;
  const aColor = page.accentColor;
  const usableOuterWidth = width - 6;
  const usableSentenceWidth = width - 10;
  const out = [];

  out.push(...renderHeader(width, pageIndex, totalPages).split('\n'));
  out.push('');
  out.push(drawTopBorder(width, `${ANSI.bgBadge}${aColor}${ANSI.bold} ${page.badge} ${ANSI.reset}`, bColor));
  out.push(drawBoxRow('', width, bColor));
  for (const tLine of wrapText(page.title, usableOuterWidth)) {
    out.push(drawBoxRow(`${ANSI.bold}${ANSI.white}${tLine}${ANSI.reset}`, width, bColor));
  }
  for (const subLine of wrapText(page.subtitle, usableOuterWidth)) {
    out.push(drawBoxRow(`${aColor}${subLine}${ANSI.reset}`, width, bColor));
  }
  out.push(drawBoxRow('', width, bColor));
  out.push(drawDivider(width, bColor));
  out.push(drawBoxRow('', width, bColor));

  for (let sIdx = 0; sIdx < page.sentences.length; sIdx++) {
    const wrappedLines = wrapText(page.sentences[sIdx], usableSentenceWidth);
    for (let lIdx = 0; lIdx < wrappedLines.length; lIdx++) {
      const prefixDone = lIdx === 0 ? `${ANSI.emerald}*${ANSI.reset} ` : '  ';
      out.push(drawBoxRow(`${prefixDone}${ANSI.white}${wrappedLines[lIdx]}${ANSI.reset}`, width, bColor));
    }
    if (sIdx < page.sentences.length - 1) {
      out.push(drawBoxRow('', width, bColor));
    }
  }

  out.push(drawBoxRow('', width, bColor));
  if (page.snippetItems && page.snippetItems.length > 0) {
    const innerWidth = width - 6;
    const usableInner = innerWidth - 6;
    const formattedSnippetLines = formatSnippetItems(page.snippetItems, usableInner, aColor);
    out.push(drawBoxRow(drawTopBorder(innerWidth, `${ANSI.muted}${page.snippetTitle}${ANSI.reset}`, ANSI.darkGray), width, bColor, 2));
    for (const sLine of formattedSnippetLines) {
      out.push(drawBoxRow(drawBoxRow(sLine, innerWidth, ANSI.darkGray, 2), width, bColor, 2));
    }
    out.push(drawBoxRow(drawBottomBorder(innerWidth, '', ANSI.darkGray), width, bColor, 2));
    out.push(drawBoxRow('', width, bColor));
  }
  out.push(drawBottomBorder(width, `${ANSI.emerald}Page ${pageIndex + 1} of ${totalPages} complete (Press -> for next)${ANSI.reset}`, bColor));
  out.push('');
  out.push(...renderControlFooterBox(width, pageIndex, totalPages, false).split('\n'));
  return out;
}

function renderFullStaticPage(page, pageIndex, totalPages, width) {
  process.stdout.write(ANSI.clearScreen);
  for (const line of buildStaticPageLines(page, pageIndex, totalPages, width)) {
    console.log(line);
  }
}

function runSelfTest() {
  if (PAGES.length !== 8) {
    console.error(`FAIL: expected 8 pages, got ${PAGES.length}`);
    process.exit(1);
  }
  for (const w of [80, 92, 100, 106]) {
    for (let i = 0; i < PAGES.length; i++) {
      const lines = buildStaticPageLines(PAGES[i], i, PAGES.length, w);
      for (let idx = 0; idx < lines.length; idx++) {
        const l = lines[idx];
        if (!l) continue;
        const vLen = visibleLength(l);
        if (vLen !== w) {
          console.error(`FAIL: page ${i + 1} width ${w} line ${idx} has visibleLength=${vLen} != ${w}`);
          process.exit(1);
        }
      }
    }
  }
  console.log('welcome.js self-test: PASS (8 pages, strict border alignment across 80..106 cols)');
  process.exit(0);
}

async function renderPageAnimated(page, pageIndex, totalPages, width, skipInitialAnimation = false) {
  if (skipInitialAnimation) {
    renderFullStaticPage(page, pageIndex, totalPages, width);
    return null;
  }

  const charDelay = 34;
  const sentencePause = 950;
  const bColor = page.borderColor;
  const aColor = page.accentColor;
  const usableOuterWidth = width - 6;
  const usableSentenceWidth = width - 10;

  process.stdout.write(ANSI.clearScreen);
  console.log(renderHeader(width, pageIndex, totalPages));
  console.log('');
  console.log(drawTopBorder(width, `${ANSI.bgBadge}${aColor}${ANSI.bold} ${page.badge} ${ANSI.reset}`, bColor));
  console.log(drawBoxRow('', width, bColor));
  for (const tLine of wrapText(page.title, usableOuterWidth)) {
    console.log(drawBoxRow(`${ANSI.bold}${ANSI.white}${tLine}${ANSI.reset}`, width, bColor));
  }
  for (const subLine of wrapText(page.subtitle, usableOuterWidth)) {
    console.log(drawBoxRow(`${aColor}${subLine}${ANSI.reset}`, width, bColor));
  }
  console.log(drawBoxRow('', width, bColor));
  console.log(drawDivider(width, bColor));
  console.log(drawBoxRow('', width, bColor));

  for (let sIdx = 0; sIdx < page.sentences.length; sIdx++) {
    const wrappedLines = wrapText(page.sentences[sIdx], usableSentenceWidth);
    for (let lIdx = 0; lIdx < wrappedLines.length; lIdx++) {
      const lineText = wrappedLines[lIdx];
      const prefixActive = lIdx === 0 ? `${aColor}>${ANSI.reset} ` : '  ';
      const prefixDone = lIdx === 0 ? `${ANSI.emerald}*${ANSI.reset} ` : '  ';

      for (let c = 1; c <= lineText.length; c++) {
        const partial = lineText.slice(0, c);
        const cursor = c < lineText.length ? `${aColor}_${ANSI.reset}` : '';
        process.stdout.write('\r' + drawBoxRow(`${prefixActive}${ANSI.white}${partial}${ANSI.reset}${cursor}`, width, bColor));
        const interrupt = await sleepInterruptible(charDelay);
        if (interrupt) {
          if (interrupt === 'right_or_finish') {
            renderFullStaticPage(page, pageIndex, totalPages, width);
            return null;
          }
          return interrupt;
        }
      }
      process.stdout.write('\r' + drawBoxRow(`${prefixDone}${ANSI.white}${lineText}${ANSI.reset}`, width, bColor) + '\n');
    }
    if (sIdx < page.sentences.length - 1) {
      console.log(drawBoxRow('', width, bColor));
      const interrupt = await sleepInterruptible(sentencePause);
      if (interrupt) {
        if (interrupt === 'right_or_finish') {
          renderFullStaticPage(page, pageIndex, totalPages, width);
          return null;
        }
        return interrupt;
      }
    }
  }

  console.log(drawBoxRow('', width, bColor));
  if (page.snippetItems && page.snippetItems.length > 0) {
    const interruptBeforeSnippet = await sleepInterruptible(350);
    if (interruptBeforeSnippet) {
      if (interruptBeforeSnippet === 'right_or_finish') {
        renderFullStaticPage(page, pageIndex, totalPages, width);
        return null;
      }
      return interruptBeforeSnippet;
    }

    const innerWidth = width - 6;
    const usableInner = innerWidth - 6;
    const formattedSnippetLines = formatSnippetItems(page.snippetItems, usableInner, aColor);
    console.log(drawBoxRow(drawTopBorder(innerWidth, `${ANSI.muted}${page.snippetTitle}${ANSI.reset}`, ANSI.darkGray), width, bColor, 2));
    for (const sLine of formattedSnippetLines) {
      console.log(drawBoxRow(drawBoxRow(sLine, innerWidth, ANSI.darkGray, 2), width, bColor, 2));
      const interruptLine = await sleepInterruptible(120);
      if (interruptLine) {
        if (interruptLine === 'right_or_finish') {
          renderFullStaticPage(page, pageIndex, totalPages, width);
          return null;
        }
        return interruptLine;
      }
    }
    console.log(drawBoxRow(drawBottomBorder(innerWidth, '', ANSI.darkGray), width, bColor, 2));
    console.log(drawBoxRow('', width, bColor));
  }

  console.log(drawBottomBorder(width, `${ANSI.emerald}Page ${pageIndex + 1} of ${totalPages} complete (Press -> for next)${ANSI.reset}`, bColor));
  console.log('');
  console.log(renderControlFooterBox(width, pageIndex, totalPages, false));
  return null;
}

async function main() {
  if (process.argv.includes('--self-test')) {
    runSelfTest();
    return;
  }

  const seenPages = new Set();

  process.stdout.write(ANSI.hideCursor);
  process.on('SIGINT', () => {
    process.stdout.write(ANSI.showCursor + '\n');
    process.exit(0);
  });

  setupKeyboardListener();

  try {
    let currentPage = 0;
    let forceAnimate = false;

    while (currentPage >= 0 && currentPage < PAGES.length) {
      const width = Math.min(106, Math.max(80, (process.stdout.columns || 106) - 2));
      const page = PAGES[currentPage];
      const alreadySeen = seenPages.has(currentPage) && !forceAnimate;
      forceAnimate = false;

      let immediateAction = await renderPageAnimated(
        page,
        currentPage,
        PAGES.length,
        width,
        alreadySeen
      );
      seenPages.add(currentPage);

      const action = immediateAction || (await waitForNavigationAction());

      if (action === 'quit') {
        break;
      } else if (action === 'right_or_finish') {
        if (currentPage < PAGES.length - 1) {
          currentPage++;
        } else {
          break;
        }
      } else if (action === 'prev') {
        currentPage = Math.max(0, currentPage - 1);
      } else if (action === 'replay') {
        forceAnimate = true;
      } else if (action && action.startsWith('jump:')) {
        const target = parseInt(action.split(':')[1], 10);
        if (target >= 0 && target < PAGES.length) {
          currentPage = target;
        }
      }
    }
  } finally {
    process.stdout.write(ANSI.showCursor + '\n');
  }
}

main();
