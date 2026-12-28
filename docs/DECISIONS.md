# Brain decisions

## 2026-11-30 — sync.sh starts no pager, and a terminal fixture runs as CI runs it

**Policy:** sync_pager=none
**Policy:** terminal_fixture=no-term-under-timeout

**Decision:** `sync.sh` exports `GIT_PAGER=cat`. The fixtures that give a script a terminal (`_sync_typed` in `verify.sh`, `bsync_typed` in `hooks/trust-test.sh`) run it with no `TERM` and under `timeout -k 5 120`. The `verify.sh` one sets `PAGER` to a script that leaves a mark, and fails when the mark exists. `playbooks/brain-update.md` tells the agent to read the CI run after the push.

**Why:** CI runs 46454154054 (`430b23b`) and 46456059395 (`405996e`) did not finish: both jobs sat until the 15-minute limit. The person-gate fixture answers `change trust` through `script`, so `sync.sh` had a terminal for the first time in a test. Its `git log -1` lines then opened `less`. The runner has no `TERM`, so `less` printed `WARNING: terminal is not fully functional` and `Press RETURN to continue`, and waited. `verify.sh` passed on this machine five times, because `TERM` is set here and `less -F` leaves at once. The two commits were pushed and reported as done with their runs unread. Reproduced in an `ubuntu:24.04` container with `less` installed and `TERM` unset; the same container without `less` passed.

**Rejected:** `git --no-pager` on the two lines only: the next `git log` added to the script pages again. `TERM=dumb` in the workflow file: it hides the wait on the runner, and a person's `sync.sh` on a bare console still waits. Dropping the typed fixtures: they are the only test that a person can pass the gate. Raising the job limit.

## 2026-11-30 — A trust change is held where it arrives, and every other update arrives by itself

**Policy:** trust_files_pull=person-at-terminal
**Policy:** one_command_current=1config-pull-then-setup

**Decision:** `hooks/brain-sync.sh` asks `hooks/person-gate.sh` whether the commits it is about to take change `BRAIN_REMOTE`, `BRAIN_SIGNERS`, or `BRAIN_SIGNERS.asc`. When none does, it fast-forwards as before and nobody is asked. When one does, the login pull takes nothing and exits 7, and the dashboard shows a warn with the command. `1config pull` runs the same script with `--ask`: it shows the diff, reads `change trust` from the terminal, takes the commits, and then runs `setup.sh`. `sync.sh` holds an incoming trust change in its first step the same way. The gate prints the diff to the terminal itself when its output is piped.

**Why:** The owner asked for everything needed behind "2026-11-30 — A change to who the brain trusts is published by a person", and for the other machine to simply have the latest. The first gate sits in `sync.sh`, so a plain `git push` went around it and the second machine installed the result at login. Held where it arrives, the path it took does not matter. The hold is on three files that change when a fork is made or a key is added, so the automatic path is untouched for every other commit, which is nearly all of them. `1config pull` used to pull and leave the install to a second command; one command is what "simply have the latest" means when a machine was not logged in afresh.

**Rejected:** Asking in the login dashboard: it runs at boot with nobody reading, and a question there blocks every other row. Holding the scripts as well (`sync.sh`, `hooks/brain-sync.sh`, the gate): each change to them would then need a person on every machine, which ends the automatic update; so a machine that has taken a commit which removes the hold no longer has it, and `SECURITY.md` says so. Skipping the held commit and taking the later ones: a fast-forward does not skip. Not done: a pull on resume or on the daily timer. The brain is pulled at graphical login only, so a machine that was suspended and not logged in afresh is current after `1config pull`.

## 2026-11-30 — A change to who the brain trusts is published by a person

**Policy:** trust_files_publish=person-at-terminal

**Decision:** `sync.sh` calls the new `hooks/person-gate.sh` after the fetch and before it installs or stages anything. When `BRAIN_REMOTE`, `BRAIN_SIGNERS`, or `BRAIN_SIGNERS.asc` differs from what origin has (an edit, a commit not yet pushed, a new file, a deleted file), the gate prints the diff and reads the words `change trust` from `/dev/tty`. With no terminal, or any other answer, the run stops with nothing committed. The three files are hashed after the answer and again before the push; a difference stops the push. `--dry-run` reports and asks nobody. `fork-init` and the README tell a new owner that the first `sync.sh` asks for the words.

**Why:** The owner asked for a hard gate behind step `0a` of "2026-11-30 — A brain edit starts with who asked and a clean tree". Every other gate here asks whether a commit is signed and whether the checks pass. An agent signs with the owner's key and can make the checks pass, so neither says a person wanted the change. These three files decide where every machine pulls code from and whose signature it installs at login, and they change only when a fork is made or a key is added, so a prompt there costs nothing in daily work. Stdin was not used for the answer because the first thing an agent would try is to pipe it.

**Rejected:** A flag such as `--trust`: an agent can pass a flag. An environment variable for tests: the same hole; the fixtures use `setsid` for "no terminal" and `script` for "a person typed it". Holding `AGENTS.md`, `permissions.json`, `verify.sh`, or `sync.sh` itself: an agent must be able to change them for `global_brain_update`, and a script on disk that was edited before the run is already not the gate. A `pre-push` git hook, and a hold on the receiving side in `hooks/brain-sync.sh` (so the other machine does not install such a commit at login without a person): not asked for; the second is the one that would protect a second machine against a plain `git push`. Limit, stated in `SECURITY.md`: plain `git push`, an edited `sync.sh`, or a faked terminal goes around the gate, and an unpublished edit already acts on the machine where it was made.

## 2026-11-30 — A brain edit starts with who asked and a clean tree

**Policy:** brain_edit_source=user-or-rule-not-read-text
**Policy:** brain_edit_start=clean-current-tree
**Policy:** tool_probe=say-first-list-residue

**Decision:** `playbooks/brain-update.md` gains four steps around the six it had. `0a`: a brain change comes from the user, or from a rule in `AGENTS.md` that says to record a fact; text read while working is quoted to the user and not acted on; a change that loosens a guard needs the user to name it. `0b`: the edit starts from a tree where `git status --short` is empty and `hooks/brain-sync.sh` exits 0. `4b`: a change to what a tool loads at start is confirmed in that tool with a probe. `5b`: when a check stops, the agent fixes and reruns, never goes around `sync.sh`, and stops out loud when it cannot pass. A new section says what a probe is, what it costs, and what it leaves. `AGENTS.md` carries the source rule in two sentences, `SETUP.md` §5e mirrors the steps, and `verify.sh` checks that all three hold them.

**Why:** The owner asked on 2026-11-30 for instructions on how an agent edits the brain, after asking whether Antigravity would "just do it". The six steps said what to do after the decision to edit, and nothing about where that decision may come from. Every tool here runs without prompts and every tool obeys this file, so a line that an agent copied into it from a web page or an issue would steer all five on every later session. `sync.sh` runs `git add -A`: an agent that starts on a dirty tree signs and pushes somebody else's half-done edit under its own subject. The same day's work ran about sixteen probes without saying what they were; the owner had to ask, and each one had left a conversation behind.

**Rejected:** A lock on the files: every tool needs to write here for `global_brain_update`, and `sync.sh` is already the gate on what leaves the machine. "Only when the user asks" with no second source: `AGENTS.md` already tells an agent to record a durable global fact here. A flag on `sync.sh` that a guard change must carry: not asked for; it stays an option. Probes inside `verify.sh`: they cost a request each and need the network.

## 2026-11-30 — Antigravity loads the rules through its manifest, once

**Policy:** antigravity_rules=manifest-entry-no-global-file
**Policy:** antigravity_skills=native-agents-skills
**Policy:** antigravity_memory=no-store-tripwire

**Decision:** Antigravity CLI loads the canonical rules through one entry in its personal rules manifest, `~/.gemini/config/rules.json`, written by the new `setup.sh` step `1d` (`hooks/agy-config.py manifest-apply`). There is no link at `~/.gemini/AGENTS.md`; the rules links are four again, and step `1d` removes the link that `93cf378` made. `verify.sh` fails when any standalone global rules file exists under `~/.gemini/`, link or not. The per-skill links for Antigravity are removed: the CLI reads `~/.agents/skills` itself. `verify.sh` fails when an entry named like a knowledge or memory store appears under `~/.gemini/antigravity-cli/`. The rest of "2026-11-30 — Antigravity CLI is the fifth tool" stays.

**Why:** The owner asked whether the double load could be fixed. Measured with `agy -p --output-format json`: started in `$HOME`, the link gave two rule blocks and 20,064 prompt tokens; the manifest entry gives one block and 15,323. The cause is a name: the CLI treats `.agents/` in the start folder as that project's customizations, `~/.agents/` is this checkout, and a `user_global` rule is not deduped against a workspace rule. A manifest entry is an ordinary rule under the file's own path, so it and the workspace copy are one. The owner starts sessions in `$HOME`, so the second copy was paid on most of them. The skill links were a mistake of the first install: its probe ran in `$HOME` and read the native scan as a side effect of that folder. With one link removed, `tdd` was still listed, from `~/.agents/skills`, in an empty folder. The first write-up also said no memory store was found and left out that the binary carries a Knowledge Items system and that `implicit/` holds files this repo cannot read; a check on the folder name is what can be done without a switch.

**Rejected:** Keeping the link and telling the owner not to start in `$HOME`. A manifest `exclude` of `AGENTS.md` in `~/.agents/rules.json`: probed, the workspace copy still loaded. The link and the manifest entry together: two blocks in every folder. A generated copy under `~/.gemini/config/rules/`: a second path, so two copies in `$HOME` again. A wrapper that starts the CLI in another folder. Deleting `implicit/` or a store that appears: a person reads it first. Not fixed here: Claude Code loads the file a second time when it works inside `~/.agents` (the user file and the project file are the same text). Limit: loading an `AGENTS.md` with no frontmatter through a manifest entry is observed at 1.5.20, not documented; the first reply stops being caveman if a later version drops it. All block counts are the model's own report; the token counts are the CLI's.

## 2026-11-30 — Antigravity CLI is the fifth tool

**Policy:** antigravity_rules superseded-by 2026-11-30 — Antigravity loads the rules through its manifest, once
**Policy:** antigravity_exact_allow=not-written

**Decision:** Antigravity CLI (`agy`, 1.5.20) reads the canonical rules through a fifth symlink, `~/.gemini/AGENTS.md`. The guard, `link-rules.sh`, `uninstall.sh`, the dashboard, and the vitals count five links. `setup.sh` step `1b` links the tracked skills into `~/.gemini/config/skills/`, step `5f` writes the local override to `~/.gemini/config/rules/1config-local.md` with `trigger: always_on`, and the new step `5g` runs `hooks/agy-config.py`, which replaces `permissions.allow / ask / deny` in `~/.gemini/antigravity-cli/settings.json` and sets `toolPermission`, `agentMode`, and `allowNonWorkspaceAccess`. `Bash(X *)` becomes `command(X)`. An exact allow rule is not written. `verify.sh` fails on any other global rules file under `~/.gemini/`. `SETUP.md` §4 holds the detail.

**Why:** The owner installed the CLI on 2026-11-30 and asked that it work only with this repo, like Claude and Grok. Antigravity adds every global rules file it finds to the prompt, and its `/learn` command writes such files, so one link is not enough: a second file has to be a failure. Its shell rules match as a prefix and it has no exact match, so `Bash(git branch)` copied as `command(git branch)` would allow `git branch -D`; an exact ask or deny rule copied the same way only prompts or blocks more. `agentMode` is `accept-edits` and never the CLI's default `auto`, because `auto` runs commands in a sandbox with no network and decides by itself which ones may leave it, which no other tool here does. One script holds the translation, and `verify.sh` calls the same script, as with `effective-perms.py`. The 24,000-byte cap on `AGENTS.md` was a budget; it is now also the size at which Antigravity truncates a rules file, so it cannot be raised.

**Rejected:** A generated copy of the rules, as for Cursor: the CLI follows the link (probe on 2026-11-30: one block, `RULE[user_global]`). A second link at `~/.gemini/GEMINI.md`: one file is enough, and that name belongs to Gemini CLI. `~/.gemini/config/skills.json` pointing at `~/.agents/skills`: it would list machine-local skills too. Widening exact allow rules to prefixes. Keeping "always allow" answers the CLI writes into the same lists: the lists are generated, as in the other tools. A guard that deletes a second rules file: a person wrote it or approved it, so it waits for a person, like a stray. Not fixed: a session started in `$HOME` or in `~/.agents` loads the rules twice, because the CLI reads `.agents/AGENTS.md` in the start folder and does not dedupe it against the global link. Not checked: the Antigravity App and IDE, a usage ledger for the spend page, and the shared rule lists in `~/.gemini/config/config.json`.

## 2026-11-24 — continue speaks every Since last time change

**Policy:** status_card=how-left-replies-since-full

**Decision:** `continue_project` speaks every change the GitHub fetch found under **Since last time**, one line each, at most 20 words, or `nothing new`. There is no cap. A reply still goes under **Replies** only. The rest of "2026-11-24 — continue speaks every reply" stays. No list on the status card has a cap now. `verify.sh` fails when the old wording is back in the rules or in `SETUP.md`.

**Why:** The owner asked for it on 2026-11-24, right after the Replies cap went. This heading's overflow was worse than the other two: continue does not write the file, so a fourth change was in no file and was never spoken.

**Rejected:** Keeping this one cap while the other two lists are full. Writing the overflow into `session_compact.md`: continue does not rewrite the file.

## 2026-11-24 — continue speaks every reply

**Policy:** status_card superseded-by 2026-11-24 — continue speaks every Since last time change

**Decision:** `continue_project` speaks every reply the fetch found and every `## Replies` line in `session_compact.md` that does not contain `heard`. There is no cap and no `N more replies` line. Each line stays at most 20 words. Marking a line `heard` is how it leaves the card. **Since last time** stays at most 3 lines. The rest of "2026-11-14 — speak every Left to do line" stays. `verify.sh` fails when the old wording is back in the rules or in `SETUP.md`.

**Why:** On 2026-11-24 a continue of omalauncher spoke two replies and then `6 more replies in session_compact.md`. The owner had to open the file to see who had answered, the same fault the 2026-11-14 decision fixed for Left to do.

**Rejected:** A higher cap: the same line comes back on a busier repo. Lifting the Since last time cap: the owner asked about replies, and that heading is the fetch's other news. Dropping old replies from the file by age: only the user says a reply is heard.

## 2026-11-21 — The GPG unlock machinery is removed; git calls gpg itself

**Policy:** gpg_program=plain-gpg

**Decision:** `hooks/gpg-agent-unlock.sh`, `hooks/gpg-store-passphrase.sh`, `hooks/gpg-keyring.py`, `hooks/gpg-git.sh`, and `vendor/` (jeepney) are deleted. `setup.sh` no longer sets `gpg.program`, and it unsets one that still points at the old wrapper. `sync.sh`, `checkpoint.sh`, and `notes-sync.sh` make one signing attempt and stop on a failure; none of them retries after an unlock. `hooks/gpg-sign-check.sh` is new: one test signature with pinentry off, exit 0, 1, or 3. The boot dashboard's signing row, `verify.sh`, and the panel's signing tile use that state. `verify.sh` fails when a deleted file is back or a rule or script still names one. This follows "2026-11-21 — Signing: the same key, with no passphrase" and ends "2026-08-29 — Dedicated `gpg-signing` keyring collection" and "2026-09-02 — Git signs via `gpg-git.sh`, never pinentry GUI".

**Why:** The owner removed the passphrase from the key on both machines, so there is nothing left to unlock. The machinery was 576 lines of hooks and 3,474 lines of vendored library, a login step, and a keyring file that broke five times in six weeks. With `gpg.program` set to a file that no longer exists, git cannot sign at all, which is why `setup.sh` unsets it and the login that pulls this change runs `setup.sh` before anything commits. The unset is step `0a`, ahead of the preflight: the preflight asks git for the signature of HEAD, and through a missing program git answers "unsigned", so the first version of this change stopped itself before it could repair the setting. `hooks/preflight.sh` now names any `gpg.program` that points at a program that does not exist. A second fault showed on the other machine: the pull removed the files of `vendor/`, Python's byte-code cache stayed, and the check for "is the old machinery back" failed on the empty shell of a directory. `setup.sh` now removes a `vendor/` that holds nothing but that cache, and `verify.sh` counts `vendor/` only when it holds a real file.

**Rejected:** Keeping the wrapper for a fork whose key has a passphrase: it would keep the library and the keyring code alive for a case the owner does not run, and plain gpg already asks such a person once per agent session of gpg-agent. Opening pinentry from a script on a failed signature: an agent has nobody to type. Deleting the old `gpg-signing.keyring` file from a script: it holds a passphrase, and removing a keyring file is the owner's step.

## 2026-11-21 — Signing: the same key, with no passphrase

**Policy:** signing=key-no-passphrase

**Decision:** The owner's signing key keeps its identity and loses its passphrase, one machine at a time (`gpg --passwd <fingerprint>`, empty new passphrase). The first machine was done on 2026-11-21. The unlock hooks (`gpg-agent-unlock.sh`, `gpg-store-passphrase.sh`, `gpg-keyring.py`, `gpg-git.sh`) and `vendor/` stay until the second machine is done too, and are deleted then. `verify.sh` prints, per machine, whether the key there still has a passphrase. A signing subkey per machine with the primary key offline stays possible later: `BRAIN_SIGNERS.asc` and the gate's import already carry a new subkey to another machine.

**Why:** The passphrase sat in a keyring collection with an empty master password, so any process that runs as the user could read it. It cost four hooks, a vendored D-Bus library, and a login step, and it protected only against a copy of `~/.gnupg` that leaks without the keyring file next to it. The owner chose this over the subkey path on 2026-11-21: the subkey path pays off only when the primary key moves to an offline drive, and there is none at hand. Checked on the first machine: with the agent stopped and pinentry disabled, a signature is made.

**Rejected:** Subkeys now, with the "offline" copy in a folder on the same disk: ten steps for the same exposure. Deleting the hooks today: the second machine's key still has its passphrase, and without `gpg-git.sh` it would open a pinentry window at a commit.

## 2026-11-21 — A piped check reads all of its input

**Policy:** piped_checks=has-reads-all

**Decision:** In `verify.sh` and the `hooks/*-test.sh` files, `writer | grep -q PATTERN` is `writer | has PATTERN`. `has` takes its whole input with `cat` and then runs `grep -q` on a here-string. `verify.sh` checks the helper against a 600 KB input whose match is on line 1. `checkpoint.sh` asks "is any file in conflict" with `[ -n "$(git diff ...)" ]` and no pipe.

**Why:** `grep -q` stops at the first match. A writer that is still writing then dies of SIGPIPE, and under `pipefail` the pipeline is false although the text was found. Negated, `! writer | grep -q X` is true although X is there, which is a check that passes when it should fail. Measured on this machine: 30 of 30 runs of `seq 1 300000 | grep -qx 1` end with the writer at exit 141. One new check failed for this reason on 2026-11-21, and 44 more sites had the same shape. The inputs at those sites are small today; a check must not depend on that.

**Rejected:** `grep PATTERN >/dev/null`: GNU grep may stop at the first match when its output is `/dev/null`, so it is the same trap on some versions. Turning `pipefail` off around each check: the writer's own failure would then be hidden.

## 2026-11-21 — The signers' public keys ship in the repo, and the gate imports them first

**Policy:** signers_public_keys=shipped-in-repo

**Decision:** `BRAIN_SIGNERS.asc` holds the public half of every key on `BRAIN_SIGNERS`, exported with `export-minimal`. `setup.sh` imports it and sets no ownertrust. `hooks/verify-incoming.sh` reads the file from the tip it is about to check and imports it when every key in it is already a listed signer. `fork-init` writes a fork's own file in its one commit. `verify.sh` fails when the file and the list name different keys. This is the first step of the move to a signing subkey per machine (the plan of 2026-11-12, option A1); the unlock hooks and `vendor/` stay until every machine signs with a passphrase-less subkey.

**Why:** A commit signed by a new subkey shows `%G?` = `E` on a machine that holds only the old public key, so its login pull would refuse that commit and every commit after it until someone imported the key by hand. A rehearsal on a throwaway key (GnuPG 2.4.9) showed exactly that, and showed the pull working once the updated public key was imported. Reading the file from the incoming tip covers the machine that missed the commit that shipped it. The import cannot widen who may sign: the fingerprint list is read from this checkout, and gpg accepts a subkey only with a binding signed by its primary key. This reverses one line of "2026-11-20 — Other people install from a fork, and setup checks before it writes", which rejected a key file because it carries the key's email; the owner allowed it on 2026-11-21, and that email is on every public commit already.

**Rejected:** Importing whatever key file the tip carries: a pushed file could fill the keyring with other people's keys. A keyserver fetch at login: a network dependency in the gate, and a third party's answer. Telling the owner to import by hand on each machine: that is the stuck state this avoids.

## 2026-11-21 — AGENTS.md is a core and playbooks, capped at 24,000 bytes

**Policy:** rules_file=core-plus-playbooks

**Decision:** `AGENTS.md` holds the hard rules and one table, `## Playbooks — read before you act`. Each row is a condition and a path under `~/.agents/playbooks/`. Seventeen playbooks hold the bodies: the six triggers, the status card, machine notes, foreign checkouts, the guards and their flags, detached runs, the signing unlock, the permission fan-out, the toolchains, herd boards, the bar widget, and the boot dashboard. A playbook is markdown: `# Title`, then `Read when: <condition>`, then the text. The bytes were moved, not reworded: a script checked that every line of 40 characters or more of the old file is in the new file or in a playbook. `AGENTS.md` went from 83,442 bytes to about 17,400. `verify.sh` section `[playbooks]` fails when the table and the directory differ, when a named path does not exist, or when `AGENTS.md` is over 24,000 bytes. Nothing moved to a file that only one machine loads: the owner's taste is the repo.

This reverses three earlier entries on this one point. "2026-10-09 — Claude reads project AGENTS.md; the hook is a fallback" rejected "Splitting the rules file into on-demand markdown" with the sentence "A side file the model might open is not loaded by any of them." "2026-10-09 — Oracles, policy keys, kill tokens, brain checkpoint refuse" said "No line cap on `AGENTS.md`". "2026-11-12 — Review items left as they are" kept both as item 2. The rest of each entry stands.

**Why:** The file is loaded by every session of every tool, and by 2026-11-21 it was 83 KB: about 13 KB of hard rules, 31 KB of trigger bodies, and 39 KB that described how scripts, the bar widget, and one machine work. A session that never checkpoints paid for the checkpoint exit table on every turn. The owner asked on 2026-11-21 for triggers in the file and bodies elsewhere, "like skills". The sentence that rejected this was a risk, so it was measured. In a scratch project, `continue_project <path>` was run headless four times in each tool, and each transcript was searched for a file-read tool call on the playbook path, not for the model saying the name:

| Tool | Runs | Read `continue-project.md` | Read `status-card.md` |
|---|---|---|---|
| Claude Code | 4 | 4 | 4 |
| Grok | 4 | 4 | 4 |
| OpenCode | 4 | 4 | 4 |
| Cursor Code | 4 | 4 | 4 |

Cursor read the file by its path under `~/.agents`, outside the workspace, with no generated copy.

**Rejected:** Skills in place of playbooks: a skill loads by its description, and Cursor does not get the tracked skills. A copy of each playbook as a Cursor rule: the probe shows the path read works. Moving only the script and widget description and keeping the trigger bodies: the owner chose bodies out. A probe that asks the agent which file it would read: the answer is the model's memory of the table, not what it does. A cap near the present size: one new hard rule should not fail the check.

## 2026-11-21 — fork-init rewrites the repo name in a fork's AGENTS.md

**Policy:** fork_repo_name=fork-init-rewrites-one-sentence

**Decision:** `hooks/fork-init.sh` rewrites one sentence of `AGENTS.md`: "The GitHub repo is `owner/repo` (`git@host:owner/repo.git`, `https://host/owner/repo.git`)". It goes into the same signed commit as the four owner files. `AGENTS.md` no longer names the notes repo; it points at `NOTES_REMOTE`. A second run with the name already right is still a no-op.

**Why:** After `fork-init`, a fork's rules still told every agent that the repo is `FirstIntegral/1config`. An agent told to change "the brain" reads that sentence as the place it edits and pushes. The owner chose the rewrite on 2026-11-21 over a sentence that names no repo.

**Rejected:** A sentence that points at `BRAIN_REMOTE` and names no repo: the owner wants the name in the rules. Replacing every `FirstIntegral` in the file: the plugin id `firstintegral.1config` and the licence line are not the fork's to change.

## 2026-11-21 — verify.sh: a check runs the behaviour, says what it checked, and reads no machine in repo scope

**Policy:** verify_checks=behaviour-first

**Decision:** New fixtures live in `hooks/*-test.sh`. Each prints `ok <what>` or `FAIL <what>` per case, and `verify.sh` replays the lines through `run_fixtures`, which fails when a file stops early or runs no case. Seven such files hold 89 cases. Twelve checks that only read a document for a word a fixture already proves are gone. Nine checks that read a script's text are replaced by a run of the script, or cut down to the part nothing can run, with a `# keep:` line that says why. A check's `ok` text says what it looked at. `verify.sh --repo` no longer reads the resume shim under `/usr/lib`, the installed bar plugin, this machine's `opencode`, this machine's Claude settings, or this machine's tool versions, and it does not run `checkpoint.sh` against the real checkout.

**Why:** The review of 2026-11-20 counted 320 `ok` sites: 132 ran a fixture, 45 read machine state, 48 read a document, 58 read script source, 34 were static. Four were false greens: the welcome self-test printed OK when `node` was absent, the loader fixture hid a crash behind `|| true`, a dry-run check accepted five exit codes, and `digit-refuse-test.sh` computed a listing it never compared. A source grep broke on a rewrite of `notes-sync.sh` that kept the behaviour, and a grep for `--ff-only` would have stayed green through the tag bug in the same file. One new check failed for a reason of its own: `printf | grep -q` under `pipefail` dies of SIGPIPE on a large input, so it uses a here-string.

**Rejected:** Deleting every source grep: the QML panel, a prompt that needs a terminal, and `setup.sh`'s own call of the notes clone cannot be run in a fixture. Moving the old inline fixtures out of `verify.sh` as well: they pass, and the move would be a rewrite with no finding behind it. Keeping the document greps as a parity check: the owner keeps the ones where the sentence is the only implementation, and these twelve are not that.

## 2026-11-21 — The panel survives one bad source, and two limits are written down

**Policy:** deny_rules=exact-text-limit-stated
**Policy:** autonomy_off_allowlist=interpreters-stay-limit-stated

**Decision:** `usage.py` runs each source's reader through one guard: a fault gives that card "data could not be read" and the other cards stay. A failed OpenCode Go read is recorded and not tried again for ten minutes unless the read is forced. `orx-ledger.sh` checks the `created_at` column it sorts by. `SECURITY.md` says the deny rules match exact text, and it names the allowlisted commands that can run any other command while Bash autonomy is off. `verify.sh` fails when an interpreter is on the allowlist and not in that sentence.

**Why:** Only `sqlite3.Error` was caught around the OpenCode reader, so one row with a text timestamp raised `ValueError` and the panel printed nothing. An expired Go key was asked again at every timer tick, eight seconds each. A renamed sort column gave a traceback where the script promises exit 2. The owner's answers 2 and 3 of 2026-11-21: no list of deny spellings, and `python3`, `find`, `sed`, `awk` stay on the allowlist, both stated in `SECURITY.md`.

**Rejected:** Catching `Exception` inside each reader: one guard at the call site covers a reader added later. A deny list with common spellings: it is never complete. Moving interpreters to `ask`: the person who turns autonomy off would be prompted on most turns.

## 2026-11-21 — Digit refuse checks year-shaped numbers, and widths are not measurements

**Policy:** digit_refuse_years=checked-allow-year-line

**Decision:** `hooks/digit-refuse.py` treats a number from 1900 to 2099 as a token. A year the prose names is allowed by one `allow-year=<year>` line in `digit-refuse.cfg`, exact, and a value that is not a year is exit 2. The miss line for such a number names that line. A number directly in front of `\linewidth`, `\textwidth`, `\columnwidth`, `\paperwidth`, a height of the same family, `\baselineskip`, `\hsize`, or `\vsize` is not a token. The optional arguments of the untypeset commands are blanked with their braces.

**Why:** Every integer from 1900 to 2099 was skipped as a year, so a result such as 2048 in prose was never checked against a table: the gate had a hole exactly where a four-digit count lives. `\includegraphics[width=0.85\linewidth]{f}` failed the build, because the blanking looked for `{` right after the command name and left the option text in place, and `0.85` read as a measurement. The owner chose the check on 2026-11-21.

**Rejected:** Guessing from the words around the number ("in 2019", "since"): the gate's rule is exact characters and no reading. A range or a pattern in `allow-year`: one line per year keeps a result from riding in on a range. Skipping only the current year: a paper names other years.

## 2026-11-21 — The updater keeps its token and its lock to itself

**Policy:** updater_github_token=not-exported

**Decision:** `updater/update-apps.sh` holds the GitHub token in a shell variable and takes it out of the environment at start. `opencode upgrade` is given it by name. Every program the script starts gets `9>&-`. `1config-updater.service` is `Type=exec` with `RuntimeMaxSec=60min`. `hooks/scheduler.sh` writes a person's crontab lines back unchanged.

**Why:** The token was exported, so `grok update` and `claude update`, two vendors' programs, ran with a GitHub credential they do not use. The run lock is a file descriptor, and a child that inherited it and stayed alive would have kept the lock after the script ended. A `oneshot` unit holds its start job until the script ends, and the script may wait 34 minutes for the network. `grep -v '^$'` on the way into `crontab -` deleted the blank lines of a person's own crontab at install and at removal. `hooks/updater-test.sh` runs the whole updater with stub tools and showed the token in `grok update`'s environment and the lock among its file descriptors.

**Rejected:** Clearing the whole environment for each tool: the tools need `HOME` and `PATH`, and a list of what to keep would go stale. A timer in place of the service: the dashboard wants the run early in the login, and the lock already orders the two.

## 2026-11-21 — The pull works on commit ids, a diverged brain is gated, and "own key" means a secret key

**Policy:** brain_pull_refs=full-names-resolved-once

**Decision:** `hooks/brain-sync.sh` and `sync.sh` fetch with `--no-tags`, resolve `refs/heads/main` and `refs/remotes/origin/main` to commit ids once, and use those ids for the count, the gate, and the merge. A diverged checkout runs the gate from the fork point: `brain-sync.sh` exits 5 or 6 when the commits on origin are web-flow or unsigned, and `sync.sh` prints a merge command only when they pass. `hooks/verify-incoming.sh` finds this machine's own key in the secret keyring. `hooks/gpg-git.sh` returns gpg's exit code. The dots gate in `boot-dashboard/dashboard.sh` is one function; a fetch that fails stops the pack sync. `dashboard.sh` exits 2 on an argument it does not know. `README.md` and `AGENTS.md` name `1config pull` for an existing machine.

**Why:** With a tag named `main` on the remote, `git rev-parse main` read the tag, the login pull printed "up to date", and an unsigned commit sat on the branch unseen. The gate checked two ids and the merge then took a ref name, which a second fetch could move in between. A diverged brain got "merge by hand: git merge origin/main" with no word on whether those commits were signed. The own-key lookup took the first public key that matched `user.signingkey`; with an email there, an imported look-alike key was accepted as this machine's own. `rc=$?` after `fi` is always 0, so `gpg-git.sh` reported a failed `--verify` as success. When the dashboard's fetch of the dots pack failed, the pack's own sync fetched again and applied what it got with no gate. `AGENTS.md` told people to run `git pull`, which skips the gate. `hooks/trust-test.sh` reproduced each one first. A fixture that passed an unknown flag made the real dashboard run and rewrite the close slip, which is why unknown arguments now stop.

**Rejected:** A lock around gate and merge: merging the checked id needs none. Refusing to run when a tag named `main` exists: the tag is harmless once names are full. Gating a stale origin ref when the dots fetch fails: stopping is simpler, and offline there is nothing new to apply.

## 2026-11-21 — Config edits are parsed before they are written, and the preflight asks first

**Policy:** grok_config_edit=parse-before-write

**Decision:** Step 2 of `setup.sh` is `hooks/grok-config.py switches`. It edits `~/.grok/config.toml` by line, parses the result, reads the three switches back, and writes only then. `hooks/preflight.sh` runs it with `--check`, which also names a `[permission]` key that step `5c` would stop on. `hooks/local-rules.py` exits 2 on a `local.json` that is not a JSON object and on a `caveman` value outside `off`, `lite`, `full`, `ultra`, and it saves `opencode.jsonc` to the run's backups before a rewrite. The plugin copy in `setup.sh` checks that `HOME` is absolute and that the plugin directory is not a symlink before `rm -rf`.

**Why:** Step 2 was an inline editor with no check. For `[memory] # note`, an indented header, `memory.enabled = true`, `claude.agents = true` under `[compat]`, and an inline table, it appended a second table and left a file Grok could not read; each case was run against the old code and each one wrote invalid TOML. An extra `[permission]` key stopped `setup.sh` at step `5c`, after the rules links and two tool configs were already replaced. A misspelled `caveman` level, or a `local.json` with a missing brace, read as "no override". The guard before the plugin `rm -rf` compared a variable with the literal it was assigned from one line above.

**Rejected:** A TOML writer from PyPI: `setup.sh` runs on a new machine before anything is installed. Rewriting the whole file from the parsed data: comments and key order are the person's. Editing an inline table: rare, and stopping with the key to set is one line for the person.

## 2026-11-21 — The memory wipe checks its archive, and the stub is the whole file

**Policy:** memory_wipe=archive-compared-first

**Decision:** `hooks/check-claude-memory.sh` and steps 3 and 4 of `setup.sh` copy a memory directory by content, compare the copy with `diff -r`, and wipe or delete only when the two are equal. A failed archive leaves everything in place; the guard exits 1. A `MEMORY.md` is the stub only when its whole text is the stub. A `memory` that is a symlink is archived by content, the link is replaced by a real directory with the stub, and its target is not written to. A second capture is appended to an existing `claude_memory_import.md`.

**Why:** The `cp -a` before each wipe was not checked, so a full disk or a bad backup path lost the only copy. "Clean" was a `grep` for the stub sentence, so a `MEMORY.md` with that sentence and a real memory line under it was never captured. `cp -a` of a symlink archived the link, and the stub was then written through it over a file of the person's own. A second capture before a merge overwrote the first import file. `hooks/guards-test.sh` and one more step in `hooks/stranger-install-test.sh` reproduced each one first.

**Rejected:** Making `setup.sh` call the guard for both steps: `README.md` promises a new person that their memory lands in that run's `backups/setup-<ts>/`, and the guard archives elsewhere. Skipping a symlinked memory directory: the policy is that the directory holds a stub, and a link is how a tool memory store would stay alive.

## 2026-11-21 — A stray rules file waits for a person; the stray merge is gone

**Policy:** stray_rules_file=kept-and-flagged-no-merge

**Decision:** `hooks/merge-strays.sh` is deleted. `hooks/check-links.sh` copies a diverged rules file to `backups/strays/`, compares the copy, restores the link, and lists the copy in `NEEDS-SYMLINK-MERGE`. If the copy fails, the file stays where it is and no link is made. The guard exits 2 while a listed stray exists, so the dashboard names it at every login. A person reads it, merges by hand, and deletes the stray file; the guard then drops the line, and the flag with the last line. `setup.sh` moves an installed copy of the old script into that run's backups. This replaces "2026-11-12 — The stray merge runs with no tools and tries each CLI".

**Why:** The owner's answer on 2026-11-21: text from a stray must not become a rule without a person. The old script appended a model's reply to the file every tool obeys before anyone read it. Only the first line of the reply was checked, the stray had no size limit, and the stray was deleted after a merge and after a `SKIP`, so a wrong `SKIP` lost the only copy. `check-links.sh` did not check its `cp`, so a file could be replaced by the link with no copy kept; a new person's own `~/.claude/CLAUDE.md` took that path. The dashboard read `$?` after `fi`, which is always 0, and showed the flag only on the day it was raised.

**Rejected:** Keeping the script with caps and a kept stray: it would still write to `AGENTS.md` unread. A staging file the model writes for a person to approve: one more file to read, and the stray is already that file. Keeping a script of that name to tidy the flag: the guard does it in eight lines.

## 2026-11-21 — Notes: a signature gate, a checkout id, and a way out of a failed push

**Policy:** notes_incoming=signed-by-listed-key
**Policy:** notes_base_key=checkout-id

**Decision:** `notes-sync.sh` runs `hooks/verify-incoming.sh` on what it fetched before it uses any of it. A base row is keyed by a random id in the checkout's git directory, not by the checkout's path. Local notes commits that cannot fast-forward are moved to `refs/notes-sync/parked/`, their base rows go back to the last shared blob, and the clone is reset to the remote branch. The 3-way merge runs before the "one copy holds the other" shortcut, and the shortcut needs the shorter copy to still hold the base. A notes key part that is `..`, `.git`, or holds a character outside `a-z 0-9 . _ -` is skipped. The blocked names match at any depth, the denied names include the list in `hooks/secret-scan.sh`, and a symlink is judged by its target's name.

**Why:** `SECURITY.md` said a push credential alone cannot change what a machine runs, and the notes pull installed any commit: an agent reads `session_compact.md` first and acts on it. With the base keyed by path, a project cloned again at the same path looked like a local delete, never got its notes back, and exited 23 once the other machine edited. A push that failed left a local commit, and after the other machine pushed, every later run exited 1. The shortcut took the longer copy before the 3-way merge ran, so a finished item that one machine had removed came back. An origin of `https://github.com/../../x` wrote outside the notes clone. `sub/session_transcript.md`, `id_rsa`, `.netrc`, a `.p12` file, and a link to `.env` all rode. `hooks/notes-sync-test.sh` reproduced each one first.

**Rejected:** `git merge` or a rebase in the notes clone for the failed-push case: a conflict there needs the same per-file merge this script already has, so the commits are redone from the project files in one path. Dropping the local commits without a ref: the script's rule is that nothing is discarded. Signing every existing notes fixture to run the gate everywhere: the gate has its own fixtures, and a test root can never be the real clone. Refusing every file whose name starts with a dot in the key: `.github` is a real repository name.

## 2026-11-21 — Checkpoint exit 16, and "current" means the push remote

**Policy:** checkpoint_not_ready=exit-16

**Decision:** `checkpoint.sh` exits 16 and changes nothing on a detached HEAD, or while a merge, a rebase, a cherry-pick, or a revert is in progress. The notes sync still runs. The fetch is `git fetch --prune`. Commits that still need a push are counted against the push remote's branches only. A notes sync that fails turns exit 0 or 3 into 21, and any other exit stays. Exit 2, usage, is in the table in `AGENTS.md`.

**Why:** `git add -A` in the middle of a merge committed the conflict markers. A commit on a detached HEAD was on no branch. `rev-list HEAD --not --remotes` counted every remote's tracking refs: a commit that only a second remote had, or a branch deleted on the server, gave exit 3, "already current", while the push remote did not have the work. A failed notes sync replaced every exit with 21, so an unreachable remote, exit 13, was reported as a failed commit or push.

**Rejected:** Finishing or aborting the merge in the script: that is the person's work, and the script cannot tell which they want. Committing on a detached HEAD and skipping the push: the commit is lost at the next checkout. `git ls-remote` for the one branch in place of the prune: a branch that was merged and then deleted on the server would be pushed again at every checkpoint. Exit 21 for the state refusal: nothing failed, and the fix is the person's.

## 2026-11-21 — A checkpoint pushes where it looked, and stops when a guard did not run

**Policy:** checkpoint_push_target=upstream-else-origin-named

**Decision:** `checkpoint.sh` reads its push target once, from `branch.<name>.remote` and `branch.<name>.merge`, otherwise `origin`. The push names that remote and ref. The owner check reads every push URL of that remote. The foreign exclude block is written to the path git gives for `info/exclude`, and the script then asks `git check-ignore` whether the block is in effect. A block that is not in effect is exit 20. A secret scan that did not run is exit 20. Under `~/Projects/sites/*` a tracked or unignored `AGENTS.md` or `CLAUDE.md` is exit 20. Exit 15 is only the fork listed in `fork-parents.txt`; a tracked `AGENTS.md` behind another owner's push URL is exit 14.

**Why:** The review of 2026-11-20 found each of these, and a fixture in `hooks/checkpoint-test.sh` reproduced each one before the fix. The owner check read `@{upstream}` or `origin`, and the push was a bare `git push`, which follows `remote.pushDefault` and `branch.<name>.pushRemote`: the commit went to another owner's repository and the script printed "push ok". A remote with two push URLs was checked on one. In a linked worktree `.git` is a file, the exclude write failed, the script printed "exclude updated", and `AGENTS.md` and `docs/DECISIONS.md` were pushed to the fork. A scan that crashed was a warning, and the push went on. The Sites rule was prose only. Exit 15 fired for any clone of another owner's repository that tracks its own `AGENTS.md`, and committed nothing there.

**Rejected:** Following git's own choice of push remote and checking that one instead: `AGENTS.md` says the push goes to the upstream, otherwise `origin`, and a second rule for a triangular setup is one more path to get wrong. Exit 21 for a scan that did not run: nothing was committed, so it is a refusal. A new exit code for the exclude failure: it is the same case as exit 20, a private file would be published. Fixtures inline in `verify.sh`: that file is near 4,000 lines, so new cases go in `hooks/checkpoint-test.sh`, which prints one line per case, and `verify.sh` fails when the file stops early.

## 2026-11-21 — Owner answers for the hardening pass

**Decision:** The review of 2026-11-20 left questions that only the owner could answer. The owner answered them on 2026-11-21. Each one lands with its own commit; this entry is the record, so a later review does not ask again.

1. A stray rules file is never merged into `AGENTS.md` by a model. The stray is kept and a flag is raised for a person.
2. The deny rules match exact text. `SECURITY.md` says so. No list of spellings is added.
3. With Bash autonomy off, the allowlist still runs `python3`, `find`, `sed`, and `awk` without a prompt. That stays, and `SECURITY.md` says so.
4. The notes pull gets the same signature gate as the brain pull.
5. Under `~/Projects/sites/*`, `checkpoint.sh` refuses when `AGENTS.md` or `CLAUDE.md` would be committed.
6. `checkpoint.sh` stops and commits nothing on a detached HEAD, or during a merge or a rebase.
7. Where `checkpoint.sh` and the exit table in `AGENTS.md` disagree, the script changes. Only exit 2 is added to the table.
8. `digit-refuse` checks a number from 1900 to 2099 like any other number, with a way to allow a real year.
9. `fork-init` rewrites the repo name in a fork's `AGENTS.md`.
10. Nothing moves to a file that only the owner's machine loads. The owner's taste is 1config. `AGENTS.md` may shrink to rules and triggers, with the bodies in files an agent reads when the trigger fires.
11. The signers' public key may ship in the repo. Its email is the one already on every public commit.

**Why:** Each of these was a place where the code and a document disagreed, or where a fix needed a choice between two behaviours. A reader cannot settle those from the code.

**Rejected:** A list of deny-rule spellings: it is never complete, and it reads as a wall. Prompting for `python3` with autonomy off: the person who turns autonomy off would get a prompt on most turns. A personal overlay for the lines that are taste: the repo is the owner's setup, published as it is. Item 11 reverses one line of "2026-11-20 — Other people install from a fork, and setup checks before it writes", which rejected a key file because of the email.

## 2026-11-21 — 1config stays a product, and the three documents keep their own purposes

**Policy:** project_kind=product
**Policy:** doc_sources=three-documents-may-overlap

**Decision:** Two gates of the plan of 2026-11-12 are closed by the owner. That plan is kept outside the repo. Gate G5 asked whether 1config is a personal tool or a product. It is a product that other people install from a fork. "2026-09-27 — Public adoption: license, git author, red lines, local overlay, one remote" stays in force. `hooks/welcome.js` and `setup-infographic.svg` stay, and so do their same-turn rules. Gate G2 asked whether `SETUP.md` may stop restating rules. It may not. `README.md`, `SETUP.md`, and `AGENTS.md` each keep their purpose and may say the same thing. The `verify.sh` checks that hold a copied sentence in step stay.

**Why:** The walkthrough and the figure are how a new person learns what was installed. A reader of `SETUP.md` should not have to open `AGENTS.md` to follow a step. Recorded here so the next review does not reopen either gate.

**Rejected:** Deleting the walkthrough and the figure as upkeep cost. One home per fact with pointers between the documents. A generator for the shared sentences: one more program to keep true.

## 2026-11-20 — Other people install from a fork, and setup checks before it writes

**Policy:** install_path=fork-first-preflight

**Decision:** The install path for a person who is not the owner is a fork. `README.md` says fork first. `hooks/fork-init.sh` (`1config fork-init`) rewrites `BRAIN_REMOTE`, `BRAIN_SIGNERS`, `NOTES_REMOTE`, and `fork-parents.txt` from the checkout's origin and git's signing key, in one signed commit. `setup.sh` runs `hooks/preflight.sh` as step `0b`, before its first write, and stops when signing, origin, or HEAD would fail `verify.sh`. `hooks/stranger-install-test.sh` does the whole install as a stranger on a throwaway machine, and CI runs it on every push.

**Why:** A review on 2026-11-20 walked the README as a stranger. `setup.sh` ran before signing was set up, replaced the tool configs, the rules links, and the schedule, and then failed in its last step. A direct clone kept `FirstIntegral` as the owner, so the person's own projects got checkpoint exit 14 and never pushed, the private notes clone failed at every login, and the upstream key stayed a signer for commits that install at login. Nothing tested any of this, because every fixture ran as the owner.

**Rejected:** A follow mode, where a direct clone tracks upstream and installs the owner's signed commits at login. It makes one person's key remote code execution on other people's machines, and it needs "whose projects are ours" split from "where the brain comes from". Shipping the owner's public key in the repo so a direct clone verifies: `fork-init` makes the first commit the new owner's, so the key is not needed, and the file would publish the key's email address. Loosening `verify.sh` so an unsigned setup passes: signing is a hard rule here, so the check moved to the front instead. Deriving `BRAIN_REMOTE` from origin at run time: it is the allowlist, so it has to be a committed choice.

## 2026-11-20 — No notes URL means notes are off, and verify runs without TeX

**Policy:** notes_remote_empty=off

**Decision:** A `NOTES_REMOTE` file with no URL line turns machine notes off. `notes-sync.sh setup` prints `notes: off` and exits 0. `push`, `pull`, and `backfill` print `notes: skipped`. The boot dashboard shows a gray skip row, and the vitals tile reads `off` as an ok state. `verify.sh` skips the digit-refuse fixtures with an INFO line when `pdflatex` or `pdftotext` is absent. In CI the same gap is a FAIL.

**Why:** A person who forks this repo has no private notes repo on day one. Before this, an empty file was an error, the clone was retried at every login, and the dashboard warned every time. `setup.sh` calls TeX optional and lists it as MISSING without stopping, while the last step of the same script failed on it, after everything else was already installed.

**Rejected:** Making TeX a hard prerequisite. Most of the repo works without it, and the texlive-full package is several gigabytes. Skipping the fixtures in CI too: a runner image that lost TeX would then turn the whole gate off with a green run. A separate `notes_enabled` key in `local.json`: `NOTES_REMOTE` already says where notes go, so an empty one already says nowhere.

## 2026-11-20 — A replaced rules file keeps its tool in the backup name, and a new config is marked absent

**Policy:** restore_configs=absent-marker-and-named-rules

**Decision:** Step 1 of `setup.sh` is now `hooks/link-rules.sh`. A real file at a rules path is saved as `rules-<tool path>-<name>` before the link replaces it, and a failed copy leaves the file alone and stops setup. When a tool config does not exist at the start of a run, `setup.sh` writes `<name>.absent` into that run's backup directory. `uninstall.sh --restore-configs` reads the marker and removes the config, after saving the current copy. It also puts a saved rules file back once the link is gone.

**Why:** Three of the four rules paths end in `AGENTS.md`, and all three were saved under that one name, so two of three copies were lost. On a machine that had no tool config before the install there was no copy to restore, so `--restore-configs` printed "no saved copy" and left `bypassPermissions` on. The way out that `README.md` promises did not exist for the person most likely to want it: someone who tried the repo on a clean machine.

**Rejected:** Editing only the mode keys out of each config on uninstall. That needs a TOML and a JSONC writer inside `uninstall.sh`, and it leaves the permission lists behind. Restoring to "whatever the tool's default is" by deleting the config with no saved copy. Restoring a legacy `AGENTS.md` backup: its tool cannot be known.

## 2026-11-20 — local.json has one reader, and a flag is a real true or false

**Policy:** local_json_flags=strict-boolean-one-reader

**Decision:** `hooks/effective-perms.py` is the only reader of the two autonomy flags in `local.json`. `setup.sh` step `5a` and the permission check in `verify.sh` both call it. It reads `bash_without_prompt` and `edit_without_prompt`. A value that is not a JSON `true` or `false` is exit 2, and `setup.sh` stops. `local.json.example` lists `edit_without_prompt`. `verify.sh` takes each key in that example, runs `setup.sh --dry-run` with only that key, and fails when the tool configs come out the same.

**Why:** A review on 2026-11-20 found two faults. `README.md` promised that `edit_without_prompt` could be turned off in `local.json`, and no script read it. `setup.sh` passed the value through Python `bool()`, so `"false"` in quotes turned Bash autonomy on for a person who had asked for it off. The overlay was written out twice, once in `setup.sh` and once in `verify.sh`, and both copies had the same two faults.

**Rejected:** Accepting `"false"`, `"off"`, and `0` as false. A forgiving reader hides a typo in the one setting that removes prompts. Deleting the `edit_without_prompt` promise from `README.md`: the flag already exists in `permissions.json`, so one machine should be able to flip it. Moving the overlay into `hooks/local-rules.py`: that script owns generated rule files, not permissions.

## 2026-11-14 — speak every Left to do line

**Policy:** status_card superseded-by 2026-11-24 — continue speaks every reply

**Decision:** `continue_project` and `checkpoint_project` speak every line under `## Left to do`, in that order. Item 1 stays the next action. Each line stays at most 20 words. **How things are** stays one sentence. **Replies** stays at most 3 lines, then `N more replies in session_compact.md`. **Since last time** stays at most 3 lines. The rest of `session_compact.md` stays unread. The file list is not shortened.

**Why:** On 2026-11-14 a continue of omalauncher spoke four lines and then `6 more in session_compact.md`. The owner had to open the file to see the rest of their own open work. The 2026-10-23 cap stopped a continue from reciting the whole compact. The 2026-10-31 rejection of a higher cap was about maintainer replies, which now have their own heading.

**Rejected:** Raising the Replies cap. Raising the Since last time cap. Reading Models used, the handoff, or the GitHub log aloud. Cutting the file list down to what was spoken.

## 2026-11-12 — The updater drops a GitHub token that gets a 401; revoking one gh token ended them all

**Decision:** `updater/update-apps.sh` asks GitHub about each token candidate once (`GET /rate_limit`). A 401 skips that source and names it in the log. Any other answer, or no answer, keeps the token. `update-apps.sh --token-source` prints the source that would be used and the sources GitHub refused, with no lock, no log line, and no upgrade.

**Why:** On 2026-11-12 five old GitHub CLI tokens that sat in parked keyring files were revoked through `POST /credentials/revoke`, after the owner chose that. The token `gh` was using was not in that request. It stopped working within the minute: `gh auth status` said the token in `hosts.yml` was invalid, and the owner had to run `gh auth login` again. The endpoint's page lists `gho_` tokens and does not say that revoking one ends the others; the agent had told the owner the current login would stay, and that was wrong. Since the first commit of this review the updater takes `gh auth token` before a token file. On a machine where OpenCode is not managed by mise, a dead `gh` login would have made every boot's `opencode upgrade` fail with 401 until someone logged in again, although an unauthenticated call works.

**Rejected:** Treating any failed probe as a refusal (a machine that is offline would throw a good token away). Asking `gh auth status` (slower, and it also fails for another host's login). Leaving the order alone and telling the owner to log in (the dashboard would show a failed update for a reason that is not an update).

Before a `gho_` token goes through that endpoint again: expect every GitHub CLI login of that account to end, on every machine, and say so first.

## 2026-11-12 — GitHub guards on the brain repo: a ruleset on `main`, secret scanning, private reports

**Policy:** github_main_ruleset=signed-no-force-no-delete

**Decision:** The owner turned on three repository settings for `FirstIntegral/1config` on 2026-11-12. (1) A ruleset named `main`, active on the default branch, with no bypass actor: restrict deletions, block force pushes, require signed commits. (2) Secret scanning and push protection. (3) Private vulnerability reporting. They were applied with `gh api` after the owner said yes to each. No script in this repo manages them, and `verify.sh` does not read them, because it uses no network.

**Why:** `main` is what every machine installs at login. The signature gate protects the machines, but GitHub's copy could still be rewritten, deleted, or given unsigned commits by anything that can push, and an agent's mistaken `git push --force` is the likely case. The ruleset has no "require a pull request" and no "require status checks", because `sync.sh` pushes a signed fast-forward straight to `main` and both rules would refuse it. The local secret scan covers `sync.sh` and checkpoints only; push protection is the same check at GitHub's door for every other path, and scanning alerts the owner when a key is already in history. The report button is the private channel `SECURITY.md` already points at.

**Rejected:** Required status checks or required pull requests on `main`. A bypass list: when history must change, the owner edits the ruleset first, which is a second deliberate step. Writing these settings into `SECURITY.md` as guarantees: a setting can be switched off without a commit, and a fork has its own. Managing the settings from `setup.sh`: it would need a token with admin rights on every run.

Limits: a credential that can administer the repository can remove the ruleset. A commit made on github.com is signed by GitHub and passes the rule; the login gate still holds it for a manual pull. A pull request that carries unsigned commits cannot be merged on github.com; apply it locally, sign, and push. A machine whose signing key is not on the owner's GitHub account has its push refused.

## 2026-11-12 — CI runs the repo scope; its token is read-only and its action is pinned

**Policy:** ci=verify-repo-scope

**Decision:** `.github/workflows/ci.yml` runs on every pull request and every push to `main`, on `ubuntu-24.04`: `bash -n` and `shellcheck --severity=error -x` on every tracked shell file, `py_compile` on every tracked Python file, `verify.sh --repo` with the checkout linked to `~/.agents`, then the skill fixtures (two shell fixtures and the two `security-audit` test files under `node --test`). One step installs `texlive-latex-base` and `poppler-utils` with apt first, because the digit-refuse fixtures build real PDFs and read them back. The workflow has `permissions: contents: read`, reads no secret, and pins `actions/checkout` to commit `3d3c42e5aac5ba805825da76410c181273ba90b1` (v7.0.1) with `persist-credentials: false`. `verify.sh` fails when one of those properties goes.

**Why:** The repo had no CI, and what lands on `main` reaches every machine. The repo scope already existed so that one file serves a login and a runner. ShellCheck gates on errors only: the tree still has style warnings (a tilde inside a message string, an unused variable), and a gate that starts red teaches people to ignore it. The runner's own ShellCheck is used because the image is pinned by name and a download step would be one more thing to verify. The event is `pull_request`, so code from a fork never sees a token that can write.

**Rejected:** `pull_request_target`. An action named by tag (`@v7` moves). Warning-level ShellCheck as the gate. Running the machine scope on a runner (it has no install). Skipping the digit-refuse fixtures where TeX is missing (a skipped gate looks green). Making a green run a condition of the login pull: the signature gate already holds a merge made on github.com, and a login must not depend on GitHub's API.

## 2026-11-12 — A dry run on a copy, an uninstall that plans first, and one entrypoint

**Decision:** (1) `setup.sh --dry-run` runs the real config steps against a scratch copy of the eight files they write (`TARGET_HOME`), prints a diff per file, lists what each later step would do, and exits before any of them. (2) `uninstall.sh` prints a plan unless `--yes` is given. It removes a thing only while it is still what `setup.sh` put there, and it leaves the permission lists and modes in the three tool configs unless `--restore-configs` asks for the oldest saved copy, after saving the current one. (3) `bin/1config <command>` calls the existing scripts, and `setup.sh` links it to `~/.local/bin/1config`.

**Why:** A person deciding whether to run this had no way to see what it writes into three tool configs short of reading the installer, and no way out except by hand. The dry run executes the same code on a copy, because a separate "describe" path drifts from the code it describes. The uninstall plans first because it removes links that live sessions read; `--yes` is a red line for an agent. It does not restore tool configs by default: the tools and the owner edit those files after setup, so the oldest backup can be older than changes the owner wants. The entrypoint adds no behaviour, so there is still one place to change each script. Its link is the one thing 1config puts in `~/.local/bin`; the older sentence about not linking there was about tool binaries, and the README now says so.

**Rejected:** A dry run that only prints step names. An uninstall that deletes this checkout, `backups/`, the logs, the notes clone, or the keyring. Restoring tool configs by default. A copied `1config` binary (stale after every pull). A second implementation of any command inside the entrypoint.

## 2026-11-12 — SECURITY.md says what is not defended

**Decision:** `SECURITY.md` holds the report path, a table of when code runs, a table of guard and limit per threat, and a list of what is not defended on purpose: agents that run Bash without a prompt, a signature that means "one of the owner's machines", machines that trust each other's keys, GitHub settings, private notes that are not encrypted, the fix button, and a model's judgement. `verify.sh` checks the sections, the README link, and that the file lists every deny rule in `permissions.json`.

**Why:** The README warned that the defaults are opinionated and did not say what they imply: text an agent reads can steer it, and the command then runs with the owner's rights, the signing key included. A reader who forks this should learn that from one page, next to the guards that do exist. The report path is GitHub's private advisory button when it is offered and a details-free issue otherwise, so the file is true whether or not that setting is on.

**Rejected:** An email address in the file (the owner has not chosen one for this). Claiming branch protection, secret scanning, or push protection (repository settings, not managed from here). A threat model that lists only the guards.

## 2026-11-12 — Cursor loads the rules once, and the fourth symlink stays

**Decision:** No change to the Cursor wiring. `cursor-agent` loads the generated `~/.cursor/rules/1config.mdc`. The `~/.cursor/AGENTS.md` link stays as the fourth rules symlink. `SETUP.md` §4 records the probe.

**Why:** The review asked whether Cursor reads both files and pays for the rules twice. Probe on 2026-11-12 with `cursor-agent` 2026.11.11, ask mode, in a workspace under `$HOME` that has no project `AGENTS.md`: one copy in context, an `always_applied_workspace_rule` named `~/.cursor/rules/1config.mdc`. The CLI bundle agrees: one loader reads `<home>/.cursor/rules/**/*.mdc`, and `AGENTS.md` is read only in the workspace and its parent directories. Dropping the link would change the count in the guard, the dashboard, the vitals, and the uninstall, and it would save nothing.

**Rejected:** Dropping the symlink. Dropping the generated rule (then nothing loads). Not checked: the Cursor editor, and a workspace that is `~/.agents` itself, where the project file and the global rule are the same text.

## 2026-11-12 — Guards and the updater run from systemd user units; cron is the fallback

**Policy:** scheduler=systemd-user-units

**Decision:** `hooks/scheduler.sh install` (setup step `8`) installs the units in `systemd/` when a systemd user manager answers, and cron lines when none does. `1config-guards.timer` is daily with `Persistent=true` and also fires two minutes after login. Its service is one chain: symlink guard, stray merge, memory guard. `1config-updater.service` is enabled for `default.target`. In cron the chain is one line. Exactly one scheduler is left installed, and the other is removed only after the chosen one is confirmed. `AGENTS_SCHEDULER=cron` goes back. The directory is still `~/cron-jobs/` and the section is still called Cron guards.

**Why:** The stray merge had its own `@daily` line in the same minute as the guard that feeds it, with no ordering. `@daily` has no catch-up, so on a machine that is off at midnight the merge and the memory guard never ran except at boot. cronie was a package the brain needed and Omarchy does not ship. The crontab was rewritten on every `setup.sh`, and `crontab -l || true` meant a failed read installed a crontab with only our lines. The updater is an enabled service and not a timer because the boot dashboard waits on it before it verifies, and a timer would start after the dashboard had already looked.

**Rejected:** Running both schedulers during a transition (every guard twice, and the next reader cannot tell which is live). Renaming `~/cron-jobs/` (the vitals tiles, the dashboard, the resume shim, and both machines' logs point there). A system-level unit (needs root). `loginctl enable-linger` (a login-scoped guard is enough for a desktop, and linger is the owner's switch).

## 2026-11-12 — local.json caveman becomes one generated rule per tool

**Decision:** `hooks/local-rules.py apply` (setup step `5f`) reads `caveman` from `local.json`. For `off`, `lite`, or `ultra` it writes one small generated rule where each tool always loads rules: `~/.claude/rules/1config-local.md`, `~/.grok/rules/1config-local.md`, `~/.cursor/rules/1config-local.mdc`, and `~/.config/opencode/1config-local.md`, which it lists in OpenCode's `instructions`. No key, `full`, or no `local.json` removes all four. `verify.sh` runs `check`. `AGENTS.md` says that rule wins over the Caveman section.

**Why:** Three documents promised the opt-out and no script read the key. The canonical file is tracked and sits behind four symlinks, so it cannot hold a per-machine value, and telling every agent to read `local.json` at session start costs a tool call in every session to learn that the file is not there. Each tool has a user-level rules location that is read without a hook: Claude and Grok document a home rules directory, OpenCode documents `instructions`, and Cursor already loads the generated `1config.mdc` from the same directory.

**Rejected:** A generated copy of `AGENTS.md` as the symlink target (edits through a symlink must land in canonical). A SessionStart hook (Claude only). Removing the promise from the docs (the 2026-09-27 ADR keeps `local.json` as the opt-out).

## 2026-11-12 — The heredoc hook returns updatedInput and decides nothing

**Decision:** `hooks/heredoc-rewrite.py` prints `{"hookSpecificOutput": {"hookEventName": "PreToolUse", "updatedInput": {…}}}` with every field of the tool input carried over and the command replaced. It makes no permission decision. The scratch `io.py` opens its target with a mode, and the body keeps its last newline. `verify.sh` runs the original command and the rewrite for four cases and compares exit code, stdout, and files.

**Why:** The hook printed a top-level `decision` and `tool_input`. Claude Code reads `hookSpecificOutput` for this event and replaces the whole input with `updatedInput`, so nothing was ever rewritten, and the smoke tests only grepped the JSON. Behind that, `io.py` passed the mode as an encoding (`LookupError: unknown encoding: w`) and an appended body lost its final newline. Claude Code evaluates permission rules against the input a hook returns, so the rewrite alone is enough for the allowlist to match `python3 <file>`. An `allow` would have approved whatever stood before and after the heredoc as well.

**Rejected:** Deleting the hook (it is the documented answer to the parse-verdict prompts when autonomy is off). `permissionDecision: "allow"` limited to an empty prefix (a second classifier beside the allowlist).

## 2026-11-12 — Claude deny rules hold under bypassPermissions

**Decision:** `AGENTS.md`, `SETUP.md`, and the note in `permissions.json` say that Claude deny rules block in every mode, `bypassPermissions` included, and that an explicit ask rule can still prompt. The sentence "Claude ask/deny lists become best-effort (bypass skips checks)" in "2026-08-29 — Full Bash autonomy" is historical. Setup still writes the ask bucket empty while autonomy is on.

**Why:** Claude Code's permission-modes page, read 2026-11-12: "Deny rules block in every mode, including `bypassPermissions`." The repo told agents and forks that the deny list was advisory under the default mode, which undersold the one guard that survives autonomy.

**Rejected:** Editing the 2026-08-29 ADR in place (whole headings stay). Writing the ask rules back (the 2026-09-03 ADR omits them on purpose).

## 2026-11-12 — More review fixes that carried a choice

**Decision:** (1) `hooks/bar-widget.py` adds the bar id. It writes `shell.json` only when the file parses as JSON with a `bar.layout.right` list before the edit and the result parses and differs by exactly the one id; it backs the old file up and replaces it atomically. The `brwsk.vigil` anchor and the start-of-list fallback are unchanged. (2) `setup.sh` removes its backup directory when nothing was replaced, and removes empty `setup-*` directories from earlier runs. (3) `paper-template/lean/axiom-audit.sh` asks Lean for the axioms of every theorem in the paper's own `lean_lib` roots and prints `n/m kernel-checked Lean statements`; `build.sh` calls it and its text search skips `.lake/`. (4) `hooks/opencode-skill-list.sh` asks an already-running background service when the private server lists no skills. (5) `hooks/watch-stale.sh` sums CPU over the pid and its descendants.

**Why:** (1) The bar edit was a text insert into a file the shell reads at every start, with no check that the result parsed. (2) 118 of 146 backup directories were empty. (3) The rule defines kernel-checked by `sorryAx`, and the build only grepped for the word, including inside Mathlib under `.lake/`. (4) On OpenCode 2.2.7 the private server answers `"data":[]` while the service lists all 13 tracked skills, so the check was an INFO on every run. `opencode api` without `--standalone` may start a service, and a check must not start a daemon, so the fallback asks only one that is already running. (5) A watch on a `bash -c` wrapper read zero CPU forever.

**Rejected:** Rewriting `shell.json` through a JSON dump (it would reformat a file Omarchy and omarchy-dots also write). Pruning backup directories that hold files. Failing the paper build on a hole (the rule says a hole is a Gap). Dropping `--standalone` (the 2026-10-14 ADR chose it, and the service may not exist at login).

## 2026-11-12 — Login and sync take only commits signed by a listed key

**Policy:** incoming_signers=BRAIN_SIGNERS

**Decision:** `hooks/verify-incoming.sh <repo> <base> <tip>` walks the first-parent chain. Each commit on it needs a good signature (`%G?` is `G` or `U`) whose primary-key fingerprint is this machine's own signing key or a line in the new file `BRAIN_SIGNERS`. `hooks/brain-sync.sh` runs it before the fast-forward: exit `5` when every refused commit carries GitHub's web-flow signature (a warn that names the manual pull), exit `6` for an unsigned commit or an unlisted key (a fail). The dashboard runs the same gate on `~/Projects/omarchy-dots` before it calls that repo's `sync.sh`. `sync.sh` now fetches before it installs: behind and clean fast-forwards through the gate and re-execs, an overlap with a local edit stops, a divergence stops with the merge command. `hooks/gpg-git.sh` no longer runs the unlock hook when git only asked to check a signature.

**Why:** The dashboard runs `setup.sh` on whatever the login pull takes, and `brain-sync.sh` took any fast-forward. `main` on GitHub has no branch protection, so a push credential alone was code execution at the next login on every machine. `sync.sh` checked outgoing signatures and nothing checked incoming ones. It also verified before it fetched, so a brain that was behind either printed "already in sync" or committed on a stale base and had its push rejected. A fingerprint list, and not "any good signature", because `G` or `U` only says the key is in this keyring. The web-flow key is left off the list because it signs every commit made on github.com, including one made through the API with a stolen token. `9950d8b` and `280af30` stay where they are; the 2026-11-01 ADR is about history, and this one is about what a login installs. `BRAIN_SIGNERS` ships the author's fingerprint so a second machine that holds that public key without ownertrust (`%G?` = `U`) keeps pulling.

**Rejected:** `git merge --verify-signatures` (tip only, and it reads the keyring's trust, not a list). Accepting the web-flow key by default. Verifying every commit in the range (a signed merge of a contributor's unsigned branch could never be pulled). A merge or a rebase inside `sync.sh`. Changing GitHub branch protection from a script (that is a repo setting and waits for the owner).

## 2026-11-12 — Ours is a host and owner pair, and one parser reads every remote URL

**Decision:** `hooks/git-url.sh` parses `[user@]host:owner/repo`, `ssh://`, `git://`, and `https://` URLs into host, owner, and repo. `checkpoint.sh` and `notes-sync.sh` both use it. The checkpoint veto (exit 14) is now "the URL parses, and its host and owner are not on a `BRAIN_REMOTE` line". For that test an ssh host goes through `ssh -G`, and a URL that is not ours is looked at once more after `insteadOf`. The notes key keeps the literal host. An unparsed URL is still not a veto.

**Why:** `slug_of` read only `git@host:` and `https://`. `ssh://git@github.com/Owner/repo.git`, `git://`, and `org-123@github.com:` were unparsed, and unparsed means no veto, so a checkpoint would have pushed to another owner's repo through any of them. The host was ignored, so the brain owner's name on another host counted as ours. Two scripts carried two parsers that disagreed about `ssh://`. An ssh config alias (`Host gh-work`) and a `gh:` alias are how two-account setups look, and a host comparison that did not resolve them would have refused the user's own repos.

**Rejected:** Treating an unparsed URL as a veto (a local path and `host:/srv/git/x.git` are deliberate remotes). Resolving the ssh alias in the notes key (an existing notes directory would be orphaned). A second allowlist file for owners.

## 2026-11-12 — A checkpoint and a sync stop on a secret-shaped string

**Decision:** `hooks/secret-scan.sh <repo> [<base>]` scans the lines a commit would add, through a scratch index. Built-in patterns cover private key blocks, the common provider token shapes, and a password inside a URL. `gitleaks` runs over the same lines when it is on PATH. A line with `gitleaks:allow` is skipped. `sync.sh` runs it before the brain commit. `checkpoint.sh` runs it too, and also refuses (exit 20) to be the first to add an untracked secret-named file or an untracked file over 50 MB. The project template `.gitignore` ignores `.env`, `.env.*` (not the sample names), `*.pem`, `*.keystore`, `*.jks`, `keystore.properties`, and `local.properties`. Checkpoint fetch and push are time-bounded.

**Why:** This repo is public and `sync.sh` runs `git add -A`. `checkpoint.sh` does the same for every project, at the end of the day, on a tree nobody has looked at. `notes-sync.sh` already refused `.env` and key files for the private repo; the public path had no such list. A file over GitHub's limit made a commit that could never be pushed without a history rewrite. The gate is on untracked files because a file the user staged or tracks is the user's decision, and `.gitignore` still decides what leaves.

**Rejected:** gitleaks as a hard requirement (`setup.sh` installs no packages, so the gate would be a no-op on a fresh machine). Scanning already-tracked files by name (`.env.example` and a repo's own fixtures). Dropping the file from the commit silently. A second exit code (20 already means "would publish what must not leave").

## 2026-11-12 — The stray merge runs with no tools and tries each CLI

**Decision:** `hooks/merge-strays.sh` gives the model no tools (`claude --tools ""`, `grok --tools list_dir --disallowed-tools Agent`, OpenCode deny-all), sends the prompt as stdin or a file, and tries `claude`, `grok`, `opencode` in order unless `MERGE_LLM_BACKEND` names one. Its PATH comes from `hooks/tool-path.sh`: the login shell's PATH, then the vendor dirs. The boot dashboard uses the same helper. The automated append stays.

**Why:** The prompt holds the bytes of a quarantined file, and the headless CLI inherited full tool access, so a line in a stray could run a command. The prompt was one argv string, capped at 128 KiB, and canonical alone is 79 KB. The hard-coded PATH had no mise directory, so on this machine no backend was found at all, and `claude` is logged out here, so a single-backend default could never merge. `AGENTS.md` says the merge is automated and needs nothing typed; that part is a decision and is unchanged.

**Rejected:** A staged proposal that waits for a person (it contradicts the automated merge). Putting mise directories into the updater's PATH (the 2026-09-01 ADR keeps them out on purpose). Sending only a diff to the model (it needs canonical to know what is already there).

## 2026-11-12 — verify.sh has a repo scope, and fixtures see no machine state

**Decision:** `verify.sh --repo` runs the fixtures, self-tests, and doc parity, and skips what only a configured machine has (symlinks, installed copies, live tool configs, crontab, the keyring, the brain's own remote and signatures). The default scope is unchanged. Every fixture path sits under one scratch root that an EXIT trap removes. Fixture sections run with their own git config, no ssh config, and a fixture `BRAIN_REMOTE` and `fork-parents.txt` (`BRAIN_REMOTE_FILE`, `FORK_PARENTS_FILE`, verify only), under the owner `fixture-owner`. Signature fixtures use two throwaway keys in a scratch `GNUPGHOME`. The `fork-parents.txt` check is about the line shape, not the omalauncher line.

**Why:** CI needs the tests without the machine. The fixtures hard-coded `FirstIntegral`, so a fork that edited `BRAIN_REMOTE` failed its own verify, and the README told forks that file was the only edit. Fixtures read this machine's global git config and wrote fixed names under `/tmp`. One file with a scope switch keeps every check where it was; moving a thousand lines into separate test files was the larger risk.

**Rejected:** A second test runner beside `verify.sh`. `GIT_CONFIG_GLOBAL=/dev/null` for the whole run (the machine checks read the global config). Removing the machine checks from the default run.

## 2026-11-12 — Review fixes that carried a choice

**Decision:** (1) `notes-sync.sh` parks a dirty notes clone with `git stash push --include-untracked` and carries on; fetch and push are bounded at 60 s; a `pull` that cannot fetch prints `notes: skipped` and exits 0. (2) `safe_rel` rejects `*`, `?`, `[`, and a backslash. (3) `boot-check.sh` asks `update-apps.sh --needs-net` and skips the network wait when no CLI needs a direct upgrade. The updater reads `gh auth token` before a token file. (4) `install-elan.sh` pins elan `v4.2.4` and its sha256 per arch. (5) `vendor/jeepney/` carries its MIT `LICENSE` and an `UPSTREAM.md`. (6) Guard and updater logs are capped. (7) The dashboard checks four symlinks and prints `?` for a CLI it cannot find.

**Why:** (1) A crash between staging and the commit left the clone dirty, and every later run exited 1 with no way out but a hand reset. A stash keeps the bytes. Offline at session start is normal and must not look like a failure. (2) The pattern was `*'*)'*`, which matches only a literal `*)`, so `docs/*.md` passed a rule that says no globs. (3) On a machine where mise owns every CLI the updater only refreshes the inventory, yet it waited 60 s for the network and the dashboard waited on it. (4) `releases/latest` with no checksum is the one download in this repo that ran unverified; the sums were checked against GitHub's server-side digests and a local download. (5) The skills each carry `LICENSE.upstream`; the one vendored library did not. 

**Rejected:** Discarding a dirty notes clone. Exit 1 for an offline pull. Asking mise whether it will update a tool. A distro elan package.

## 2026-11-12 — Review items left as they are

**Decision:** Five items from the 2026-11-12 review are not done, because an earlier decision already covers them. (1) The GPG passphrase stays in the empty-master `gpg-signing` collection (2026-08-29). (2) `AGENTS.md` stays one file with no size cap (2026-10-09, twice). (3) Bash autonomy stays on (2026-09-27). (4) No command log of agent shell calls: it is a write-only log with no reader, and `## Kept out` bans a daily diary (2026-10-21). (5) The stray merge keeps appending without a review step, and `setup.sh` keeps anchoring the bar id on `brwsk.vigil` with a fallback (2026-10-15).

**Why:** The review listed them without reading the decision log first. Recording them here stops the next review from raising them again as open.

**Rejected:** Reopening a decision because a review did not know about it.

## 2026-11-11 — explain_thing is 80% STE, and caveman stays

**Policy:** explain_thing=80-ste

**Decision:** `explain_thing` writes a discardable explainer. `explain/brief.md` is 80% STE prose. `explain/diagram.svg` is one SVG. `explain/page.html` is written only when the user asks for html, a page, or a webpage. The directory is gitignored. Checkpoint exit 20 refuses an unignored `explain/`. Foreign exclude lists `/explain/`. `notes-sync.sh` blocks `explain/` even if `notes.allow` lists it. The chat reply stays caveman and does not paste the STE files. The sentence rules live in `skills/explain-thing/SKILL.md`. That skill is original. It does not contain the ASD-STE100 dictionary. It is not an ASD product and it does not claim compliance. Video and speech APIs stay out.

**Why:** Reading model output needs a cleaner artifact than chat. Full STE needs the copyrighted dictionary. Caveman drops "the", "a", and "this", and STE keeps them, so the two voices cannot share a sentence. The soften is 80% of the way to ASD-STE100. The official issue stays a request at asd-ste100.org.

**Rejected:** Replacing caveman. Vendoring the dictionary. Writing HTML on every run. An explainer video in the brain. Committing `explain/`.

## 2026-11-10 — A GitHub reply waits for the draft in front of the user

**Decision:** A praise, help, or credit comment gets a draft in the same turn. The draft stays in the chat. Never reply on GitHub until the user has approved the draft in front of them. "Do what's needed" is not a yes to send. A maintainer merge that asks nothing stays quiet until the user asks.

**Why:** A posted #91 reply told KoderFPV to keep the credit for FirstIntegral. The user had not seen that sentence and deleted the comment. The earlier "standing yes" treated a kind comment as permission to speak for them.

**Rejected:** Posting the thanks and calling the log line enough. Treating an offer of credit as sole credit. A second rule that overrides the red line.

## 2026-11-08 — checkpoint fetches, then merges, then pushes

**Decision:** `checkpoint.sh` fetches the push remote before it decides the tree is done. Commits that this checkout lacks are taken with `git merge`. A strictly-behind branch fast-forwards. Local edits that block a fast-forward are committed, then merged. A conflict aborts the merge, keeps the local commits, pushes nothing, and exits `24`. Exit `3` is only a clean tree after a fetch that was already current. `--dry-run` does not fetch. Exit `14` does not fetch. Fetch uses `BatchMode` and `GIT_TERMINAL_PROMPT=0`. A clean merge is not a project test run.

**Why:** A checkpoint that trusted local remote-tracking refs could push, or report nothing to do, while GitHub had commits this machine had never seen. The other machine's work has to land here before this machine's work goes back. Force and rebase stay refused. A conflicted tree is not a backup.

**Rejected:** `git pull` (honors `pull.rebase`). Rebase. Stash. Leaving the conflict in the index. Treating a green merge as a test suite. Fetching on the exit `14` owner veto.

## 2026-11-07 — unlock target keeps a collection path

**Decision:** `_unlock_target` trims a Secret Service path only when it has 6 or more slashes. That is an item (`/org/freedesktop/secrets/collection/<name>/<id>`). A collection path has 5 slashes and is unlocked as itself. `fetch_live` still passes an item path. `ensure_collection` still passes a collection path. Both go through the same helper. `verify.sh` checks the `>= 6` predicate, and `self-test` checks both shapes.

**Why:** The old check was `>= 5`. A collection path matched, so unlock aimed at `/org/freedesktop/secrets/collection`. The `gpg-signing` collection stayed locked and `CreateItem` in `store()` failed. Reported by Matt Abate in FirstIntegral/1config#1.

**Rejected:** A flag on `_unlock_empty` that says item versus collection. The two callers would each have to be right, and a future caller could pass the wrong flag. The path shape already says which one it is.

## 2026-10-31 — continue speaks maintainer replies

**Policy:** status_card superseded-by 2026-11-14 — speak every Left to do line

**Decision:** `continue_project` reads comments and reviews, not only open or closed. Scope is issues and pull requests the logged-in `gh` user authored, any state, plus every issue or pull request named in that project's `AGENTS.md`, `CONTRIB-LOG.md`, or `session_compact.md`. A comment or close by someone else, newer than the compact's `Fetched YYYY-MM-DD` line, is a reply. No such line means the last 14 days. The status card speaks those under **Replies**, at most 3 lines, then `N more replies in session_compact.md`. A `## Replies` line without `heard` is spoken too. **Since last time** stays the other GitHub news, at most 3 lines. Checkpoint keeps `## Replies`, adds lines from that session's fetch, and appends `heard` only when the user said that number is heard. Continue does not write the file. The fetch does not comment, react, post, push, fast-forward, or mark notifications read.

**Why:** On 2026-10-31 a continue of omalauncher hid Simon Schubert's 2026-10-27 close of #7. The compact already had the comment. Left to do speaks 5 lines, and #7 sat in line 6. The required fetch listed open items and did not have to read a comment that left an issue open.

**Rejected:** Repeating every old maintainer comment on every continue. Raising the Left to do cap. Marking GitHub notifications read during resume. Fetching every issue on the parent repo.

## 2026-10-28 — Bar ring stays solid on a transparent bar

**Decision:** The 1config bar ring uses `bar.barForeground`, the contrast color Omarchy picks for the other icons. A hot plan and a brain fault do not recolor the ring. They pulse the dot in that same color. A failed unread snapshot still uses urgent. The ring stroke is full opacity and `max(1.75, radius * 0.2)`, with the numeral at full opacity.

**Why:** The bar is transparent over a blue sky. The old stroke was 1px at alpha 0.9, and a hot plan (OpenCode monthly at 100%) also swapped the ink for theme accent `#537CBB`. Either way the mark went faint next to the phone, wifi, and monitor icons. The tooltip still carries the plan percent.

**Rejected:** Putting the percent back on the bar. Painting the hot state in accent or gold. Leaving the hairline stroke and only changing the color.

## 2026-10-24 — OpenCode Go uses the active database key

**Decision:** The bar reads the OpenCode Go plan with the active `opencode-go` row in `~/.local/share/opencode/opencode.db` (`credential.active = 1`, newest `time_updated` first). `auth.json` is only the fallback when that row is absent. A live read that fails keeps the cached windows and sets the card status to `Go key expired. Cached <date>.` or `Go live read failed. Cached <date>.`

**Why:** OpenCode 2 stores the live Go key in the database and leaves the retired key in `auth.json`. The usage call was still sending that retired key, getting `api_key_expired`, and painting the 16 Oct cache (monthly 51%) as a current plan. The live key reports monthly 100%, rate-limited.

**Rejected:** Scraping the console. Treating an inactive database key as a candidate. Dropping the last cached windows on a failed read.

## 2026-10-23 — continue and checkpoint speak a status card

**Policy:** status_card superseded-by 2026-10-31 — continue speaks maintainer replies

**Decision:** `continue_project` and `checkpoint_project` end on one status card. **How things are** is one sentence, at most 20 words. **Left to do** is spoken as at most 5 lines; the full ordered list stays under `## Left to do` in `session_compact.md`, and the last spoken line is `N more in session_compact.md` when the list is longer. `continue_project` adds **Since last time** only after the GitHub fetch runs: `nothing new`, or at most 3 change lines. The card is the whole status. The rest of the compact stays in the file. Every rewrite puts the two headings above `## Models used` and folds the old `## Current state`, `## Where we left off`, and `## Open issues / blockers` into them without dropping an open item. Continue does not rewrite the file. Checkpoint speaks the card, then `Checkpoint saved — next step: <item 1>` plus the hash or the script's non-push reason. The shape lives in `AGENTS.md` under `### Status card`. `SETUP.md` §5b and §5c point at it. `project-template/session_compact.md` starts with the two headings.

**Why:** A continue on a busy repo was reciting every open issue, decision, and pull request. The user needs where things stand and what to do next.

**Rejected:** A second handoff file. Reading the compact aloud with a "be brief" sentence (that is what already failed). Capping the file list at 5 (that drops work). Suspending Caveman for this reply (the 20-word line already fits the card).

## 2026-10-22 — superpowers skills re-pinned at 2ce8aa15

**Policy:** superpowers_skills_pin=2ce8aa15d05bd57213e6f746f953aafb7ded7a8b

**Decision:** The five obra/superpowers skills are re-pinned from `8ca22dba` to `2ce8aa15d05bd57213e6f746f953aafb7ded7a8b` (committed 2026-10-21, one commit after `b739a8af`). `systematic-debugging` takes the secret-safe IDENTITY probe (`printenv`, and a test that does not expand the value). `requesting-code-review` takes `cut -d' ' -f1` on the example `BASE_SHA` line. `verification-before-completion`, `receiving-code-review`, and `writing-plans` had no upstream diff in the files we keep. Existing trims stay. `LICENSE.upstream` is unchanged.

**Why:** The pin was a month behind. The two hunks are the only upstream edits in these five skills, and both fit the trims we already made.

**Rejected:** Porting skills that were already rejected (using-superpowers, brainstorming, writing-skills). Taking any other file from the new commit. Rewriting the 2026-10-10 ADR, which still records the original pin.

## 2026-10-22 — reply limits from ponytail, not a second mode

**Policy:** reply_limits=ponytail-09c434ab

**Decision:** `AGENTS.md` has a short "Limits on the reply" section adapted from DietrichGebert/ponytail at `09c434ab73ca43761c5d8b0c5d341926c2fba710` (MIT, Copyright (c) 2026 DietrichGebert). End each reply with what was skipped or not checked. A shortcut with a known limit gets a code comment `shortcut: <the limit>, <when to upgrade>`. Caveman stays the only voice. The closing line is not ceremony, so caveman does not drop it.

**Why:** Those two lines are the part that changes the work. A second always-on mode would fight Caveman.

**Rejected:** Porting the ponytail skill. `/ponytail` levels. Making lazy-senior the voice. The rest of the "smallest change" ladder (already covered by the project's own rules when they apply).

## 2026-10-22 — session_compact points, lists skills, and redacts secrets

**Decision:** `project-template/session_compact.md` carries three handoff lines adapted from mattpocock/skills `skills/productivity/handoff` at `5beb35b040e3de97e54fa9e386d7e42d15c295c2` (MIT, Copyright (c) 2026 Matt Pocock). Point at specs, ADRs, and commits by path instead of copying them. List the skills the next agent should load. Redact secrets. `SETUP.md` §5 mirrors the template. A rewrite keeps the three lines.

**Why:** The compact is already the handoff. Copying a spec into it makes two sources, and a secret in it would ride to machine-notes.

**Rejected:** Porting the handoff skill. It writes a temp file, takes an argument hint, sets `disable-model-invocation`, and tells the agent to call the Skill tool. `session_compact.md` is the handoff. A second file in `/tmp`.

## 2026-10-22 — Caveman section keeps upstream's sharper rules

**Policy:** caveman_wording=bad48a0e1df55e05e3f52249afa35ecc1909ee76

**Decision:** The Caveman section in `AGENTS.md` keeps three rules from JuliusBrussee/caveman at `bad48a0e1df55e05e3f52249afa35ecc1909ee76` (Apache-2.0, Copyright 2026 Julius Brussee): never drop not, never, no, or only; 20 words maximum per sentence; quote code, paths, commands, and errors exactly. The section already used that repo's voice. The credit line sits in the section, in this ADR, and in `README.md`. This is not a new skill. `skills/migration/` is the only tracked skill from that repo.

**Why:** A dropped negation is a wrong answer, and a paraphrased path or error is a broken instruction. The section was already upstream's wording, so the Apache notice belongs with it.

**Rejected:** Porting `skills/caveman/` (the section is the voice; ultracave, megacave, and the hook status line are not this repo). Dropping not/never/no/only to save tokens. A second always-on mode.

## 2026-10-22 — research-paper-writing skill pinned from Master-cai

**Policy:** research_paper_writing_skill=77e7c2c1ba06f7d71844873147665437a03aac1b

**Decision:** Track `skills/research-paper-writing/` from Master-cai/Research-Paper-Writing-Skills at `77e7c2c1ba06f7d71844873147665437a03aac1b` (MIT, Copyright (c) 2026 Master-cai). Same install path as the other process skills. The description loads only inside `writepaper_project`, or while editing `docs/paper/` or `paper-template/`, and only for prose and claim checks. Digit-refuse still owns measurement tokens. Section guides for abstract, introduction, method, experiments, conclusion, related work, and paper review stay, each with a 1config override at the top. The example bank and the PDF flow extract do not.

**Why:** The paragraph check and the claim-evidence map are what a paper pass needs. The example bank is other people's paper text, and the flow file is a PDF extract. Numbers in prose are already a build failure.

**Rejected:** `npx skills add --global`. Loading the skill on any writing task. Vendoring `references/examples/` and `references/does-my-writing-flow-source.md`. Letting the skill write measurements that digit-refuse would then refuse. A second paper outline that replaces `writepaper_project`.

## 2026-10-22 — tdd skill pinned from mattpocock

**Policy:** tdd_skill=5beb35b040e3de97e54fa9e386d7e42d15c295c2

**Decision:** Track `skills/tdd/` from mattpocock/skills at `5beb35b040e3de97e54fa9e386d7e42d15c295c2` (MIT, Copyright (c) 2026 Matt Pocock). Same install path as the other process skills. `tests.md` and `mocking.md` stay verbatim. The description loads for test-first work, red-green-refactor, or a failing test before the change. References to `GLOSSARY.md`, `codebase-design`, and the Skill tool are removed.

**Why:** The red-green loop and the seam rule are short enough to keep. The trimmed names point at files and skills this repo does not adopt. `writing-skills` stays rejected. It depends on this skill and it is long. Adopting the loop does not adopt that package.

**Rejected:** `npx skills add --global`. Porting `writing-skills`. Keeping the Skill tool and `codebase-design` pointers. Dropping `tests.md` and `mocking.md` (both are short and they are what the skill tells you to read).

## 2026-10-22 — migration skill pinned from JuliusBrussee/caveman

**Policy:** migration_skill=bad48a0e1df55e05e3f52249afa35ecc1909ee76

**Decision:** Track `skills/migration/` from JuliusBrussee/caveman at `bad48a0e1df55e05e3f52249afa35ecc1909ee76` (Apache-2.0, Copyright 2026 Julius Brussee). Same install path as the other process skills, plus the upstream `NOTICE` copied verbatim. `verify.sh` reads a copyright phrase from a `License:` line that is either MIT or Apache-2.0. The skill keeps a forward path and a rollback path, sequences expand, migrate, verify, then contract, and does not contract unless the user asks.

**Why:** Reversible changes need an explicit stop before the destructive step. The Apache notice stays with the file because that is the upstream licence.

**Rejected:** `npx skills add --global`. Dropping `NOTICE` (upstream has one). Rewriting the NOTICE down to the one line that pertains to this skill (the verbatim file is the notice; UPSTREAM.md says which lines do not pertain). Contracting in the same turn as expand.

## 2026-10-22 — grilling skill pinned from mattpocock

**Policy:** grilling_skill=5beb35b040e3de97e54fa9e386d7e42d15c295c2

**Decision:** Track `skills/grilling/` from mattpocock/skills at `5beb35b040e3de97e54fa9e386d7e42d15c295c2` (MIT, Copyright (c) 2026 Matt Pocock). Same install path as the other process skills. The description loads only when the user says grill, and it stops at a shared understanding for a later `writing-plans` run. It does not write the plan and it does not start on creative work.

**Why:** A plan should be stress-tested on purpose. The word grill is the pointer. A skill that fires on every creative task is the brainstorming rejection.

**Rejected:** `npx skills add --global`. The upstream description, which also loads when the user wants to stress-test thinking or uses any grill-like phrase. Porting brainstorming. Treating grill as an always-on design gate.

## 2026-10-22 — writing-for-agents skill pinned from mattpocock

**Policy:** writing_for_agents_skill=5beb35b040e3de97e54fa9e386d7e42d15c295c2

**Decision:** Track `skills/writing-for-agents/` from mattpocock/skills at `5beb35b040e3de97e54fa9e386d7e42d15c295c2` (MIT, Copyright (c) 2026 Matt Pocock). Same install path as the other process skills: `!skills/writing-for-agents/` in `.gitignore`, `UPSTREAM.md`, `LICENSE.upstream`, Claude symlink via `setup.sh` step `1b`. The description loads when `AGENTS.md`, `CLAUDE.md`, or a skill is created or edited, including `global_brain_update`. `SKILL-MECHANICS.md` stays. Frontmatter is only `name` and `description`, and the description starts with "Use when". A project `CLAUDE.md` stays forbidden.

**Why:** This is the standard for the files this repo already edits. The description is the pointer, so it has to name the edit and the trigger.

**Rejected:** `npx skills add --global` (tool-local copies). Pasting the standard into `AGENTS.md` (always loaded). `disable-model-invocation` (would hide the skill from Grok and OpenCode). The upstream description, which does not start with "Use when" and does not name `global_brain_update`. `agents/openai.yaml`.

## 2026-10-21 — security-audit skill pinned from Cloudflare

**Policy:** security_audit_skill=c1c8a8c1471069fb0e188eeaff69b8e8db6564a8

**Decision:** Track `skills/security-audit/` from cloudflare/security-audit-skill at `c1c8a8c1471069fb0e188eeaff69b8e8db6564a8` (MIT, Copyright (c) 2025-2026 Cloudflare, Inc.). Same install path as the other process skills: `!skills/security-audit/` in `.gitignore`, `UPSTREAM.md`, `LICENSE.upstream`, Claude symlink via `setup.sh` step `1b`. Local trims live in that `UPSTREAM.md`. The description fires on an explicit audit, pen-test, or vulnerability hunt. A full run waits for a named agent budget and proposes profile `quick` with a cap of 40. `standard` and `deep` wait for a yes that names the profile. A tool with no subagents stops. Output stays under `~/security-audit-skill/`. Auditing `~/.agents` waits for a separate yes. Target-controlled execution stays off because Vigil is not the required OS sandbox, so those leads stay `needs_validation`. `verify.sh` reads the copyright phrase from each skill's `UPSTREAM.md` instead of requiring one fixed credit line.

**Why:** The harness is maintained, schema-checked, and already refuses unsandboxed execution. One canonical skill dir keeps it on Claude, Grok, and OpenCode. A null-budget `standard` run is the token burn reported against this skill.

**Rejected:** `npx skills add --global` (tool-local copies). The upstream description, which loads on ordinary security questions. A second hunter written here. The NØNOS proof-before-PID model from the same thread.

## 2026-10-21 — session_transcript is not collected

**Decision:** 1config does not create, append, or sync `session_transcript.md`. `create_project` does not copy it. Checkpoints do not append a wrap-up. `notes-sync.sh` does not ride it, including a `notes.allow` line. Existing files in old projects and existing blobs in machine-notes stay. Do not delete them. If a file with that name exists, do not open it. `checkpoint.sh` still refuses to commit it. The template `.gitignore` still names it. `hooks/rule-oracles.sh` still fails if a hook reads it.

**Why:** The log was write-only and had no reader. Collection kept a private file moving between machines. Old projects already have the file. Leaving those bytes in place is enough.

**Rejected:** Deleting old project files or the notes history. A new diary under another name. Keeping the append rule so the file stays current.

**Policy:** session_transcript=retired

## 2026-10-15 — grokbot-brain tracker is retired

**Decision:** `setup.sh` inserts `firstintegral.1config` after `brwsk.vigil`, else at the start of `bar.layout.right`. It does not look for `brwsk.brain`. That plugin and `FirstIntegral/grokbot-brain` are deleted. Do not reinstall them. This repo's own bar plugin stays.

**Why:** Grok Bot re-sends the whole chat on every turn. A compact file on the bot computer does not shrink that payload, and the status board does not either. The user removed the tracker.

**Rejected:** Keeping the board after the compact protocol failed. Anchoring this widget on a deleted plugin id.

**Policy:** grokbot_brain=retired

## 2026-10-15 — machine-notes clone is automatic

**Decision:** `setup.sh` and every boot-dashboard login run `notes-sync.sh setup`. `push`, `pull`, and `backfill` do the same once when the real checkout at `~/.local/share/machine-notes` is missing and `NOTES_SYNC_TEST_ROOT` is unset. A failed clone does not fail `setup.sh` or a checkpoint. The dashboard row is a warn, and the next login retries. The script still never creates the GitHub repo. SSH uses `BatchMode` and the clone is bound to 60s.

**Why:** A second machine that is behind on 1config still needed a hand-run `notes-sync.sh setup` after the boot dashboard fast-forwarded the brain. The fast-forward already runs `setup.sh`, so that boot is the clone. A machine that is already current still needs the login row, because a quiet boot does not run `setup.sh`.

**Rejected:** Leaving the clone as a manual step. Failing `setup.sh` when GitHub or the SSH key is down. Auto-cloning a `NOTES_SYNC_TEST_ROOT` fixture. Creating `FirstIntegral/machine-notes` from the script.

**Policy:** notes_clone=automatic

## 2026-10-15 — Android SDK root is HOME/Android/Sdk

**Decision:** When a project needs an Android SDK, the only root is `$HOME/Android/Sdk`. Never `$HOME/android-sdk`, never a second tree, never inside a repo. `local.properties` `sdk.dir` is the absolute path of that directory and stays gitignored. A project command sets `ANDROID_HOME` to the same directory. Look there before installing anything. If `$HOME/Android/Sdk` is absent, stop and name the path. Do not `mkdir` it. Do not run `sdkmanager`. Do not download command-line tools or platforms. `setup.sh` does not download the SDK, does not probe it, and a missing tree is not a verify failure or a vitals fault. There is no install hook.

**Why:** A 12 Oct omalauncher phone-test build found no SDK, then created `$HOME/android-sdk` (5.3G) in the home listing. That same session had already looked for `$HOME/Android/Sdk`. That is the directory Android Studio and the Gradle plugin use, so a later Studio install joins this tree. A hidden path would be missed the same way and produce a second copy. The SDK is a machine toolchain, not project files. It is not TeX: most machines never build an Android app, so a missing tree must stay quiet. On 21 Oct 2026 an agent looked at the right path, got a missing directory, and downloaded command-line tools into it. The sentence that names `setup.sh` did not stop the agent. The stop sentence names the agent.

**Rejected:** Inside the project checkout. `$HOME/.local/share/android-sdk`. Leaving `$HOME/android-sdk`. An install hook that `setup.sh` runs. A vitals tile or a verify failure when the tree is absent. A second rule that says to re-read this file.

**Policy:** android_sdk_root=HOME-Android-Sdk

## 2026-10-15 — continue_project fetches live GitHub

The reply half of this decision is superseded by "2026-10-31 — continue speaks maintainer replies".

**Decision:** `continue_project` reads the local files, then, when `origin` or `upstream` is a github.com URL, fetches open issues and pull requests before the status. Scope is the logged-in `gh` user's open items on those repos, plus any issue or pull request that the project's `AGENTS.md` or `CONTRIB-LOG.md` still calls open or waiting. The status leads with what changed. The fetch does not comment, react, post, push, or fast-forward. No GitHub remote, no `gh`, an empty list, or a failed fetch is one line, then the file-based status.

**Why:** A local log was a day behind a reply on a pull request. A reminder only in one project's `AGENTS.md` does not fire for the next project, and `session_compact.md` is rewritten at a checkpoint.

**Rejected:** A line only in each project's `AGENTS.md`. Fetching every issue on the parent repo. Commenting or pushing during resume. Treating a failed fetch as a reason to skip the rest of resume.

## 2026-10-14 — Welcome walkthrough in hooks/welcome.js with AI curation rule

**Decision:** Ship the 8-page interactive terminal welcome walkthrough at `hooks/welcome.js` (`node ~/.agents/hooks/welcome.js`, with `--self-test` checking 80..106 column border alignment). `setup.sh` runs it automatically at the end of a fresh machine's first interactive install (recording `~/.local/state/1config/welcome-shown` so subsequent `setup.sh` runs stay non-blocking). On any future brain update (`global_brain_update` or any edit under `~/.agents/**`), the AI evaluates whether the change belongs in `hooks/welcome.js`: user-facing triggers, rules, hooks, or architectural changes update the walkthrough in the same turn, while internal plumbing stays out.

**Why:** A first-install or returning user needs a fast, self-contained terminal walkthrough of the whole brain without reading 70 KB of spec, and an uncurated auto-dump would bloat the 8 pages or overflow the box borders.

**Rejected:** Keeping the walkthrough only in `/tmp`. Updating `welcome.js` on every trivial internal edit without AI judgment. Allowing unwrapped lines in the nested snippet boxes to overflow the right border.

## 2026-10-13 — Card cap is 760

**Decision:** The open card caps at 760 wide and 820 tall. `Panel.qml` uses `Style.space(760)` and `Style.space(820)`. A narrower screen shrinks the width to the larger of 440 and 46% of the screen width. The sentence "about 640 by 820" in "2026-10-09 — Ring only on the bar, open week for OpenCode" is not the live size.

**Why:** Commit `1935e35` widened the cap and updated `AGENTS.md` and `SETUP.md` in the same change, and left that older sentence at 640. A reader who treats the decision log as the spec would shrink the card.

**Rejected:** Changing `Panel.qml` back to 640 to match the stale sentence.

## 2026-10-13 — Two note copies merge

**Decision:** When this checkout and the notes repo both have a different copy of the same untracked file, `notes-sync.sh` keeps both. A log (`docs/DECISIONS.md`, `notes.allow`) keeps the shared prefix once and both new tails. `session_transcript.md` is no longer a synced log. That clause is superseded by "2026-10-21 — session_transcript is not collected". `session_compact.md` and other markdown use a clean 3-way when the edits sit apart, and otherwise write both full copies into the file, labeled `notes-sync-merge`, then push that file. Stdout is `notes: merged`. Pull publishes the merge too, so `continue_project` does not leave it on one machine. The next checkpoint rewrites a merged `session_compact.md` to one current state and does not drop either copy's open items. A delete versus an edit, a binary file, or a non-markdown path that will not 3-way clean still exits 23 and writes nothing.

**Why:** Two machines each checkpoint a week apart. `session_compact.md` is rewritten, so a later push used to stop, and a winner would drop a week of the other machine. The transcript is append-only, so the shared head stays once. No model call: a transcript must not be sent out, and the merge must be the same bytes whichever machine runs it.

**Rejected:** An mtime winner. Leaving exit 23 for markdown. An LLM rewrite of the compact. Conflict markers as the file the next session reads. Concatenating two full transcripts when they share a prefix. Splicing a patch, or any other non-markdown file, that conflicts.

## 2026-10-13 — Untracked notes ride one private repo

**Decision:** Files a project git does not track move between machines through one private repo, `FirstIntegral/machine-notes`, cloned at `~/.local/share/machine-notes`. The key is `host/owner/repo` from `origin`. `hooks/notes-sync.sh` is the only writer. `checkpoint.sh` calls it on the exits that already finished the project half, and never creates the repo. `continue_project` pulls before it reads `session_compact.md`. A checkout outside passwd-home `~/Projects/` does not sync. Both sides changed since that checkout's base → exit 23, write nothing.

The both-sides sentence above is superseded by "2026-10-13 — Two note copies merge". The rest stands.

**Why:** The other machine is usually off, so a peer sync has no mailbox. The public fork cannot hold `session_compact.md` or `CONTRIB-LOG.md`. One repo is the mailbox. Per-project repos were the other live option and stay available if a leak must be isolated. The base is per checkout because two worktrees share one clone.

**Rejected:** Notes on the public fork (orphan branch, hidden ref, encrypted blob). Syncthing or Unison as the primary. restic or borg. chezmoi or yadm. A bundle mailed as a release asset. Parking the files in grokbot-brain. An mtime winner. `git add -A` in the notes repo. A uuid for a project with no origin.

## 2026-10-12 — Foreign checkouts stay out of their repo

**Decision:** A foreign checkout is a clone we contribute back to, listed in `fork-parents.txt` as `ourOwner/repo parentOwner/repo`. Checkpoint writes our notes into that clone's `.git/info/exclude` and, when the push URL's owner is not on a `BRAIN_REMOTE` URL, commits if needed and exits 14 without pushing. A tracked `AGENTS.md` or `docs/DECISIONS.md` on that checkout exits 15. Sites and repos we own are unchanged.

**Why:** A checkpoint on omalauncher `main` tracks Simon's repo, so the push would have gone to him. `AGENTS.md` and `docs/DECISIONS.md` are not in the exit 20 leak list, so `git add -A` would have published them. A local git config flag dies on the next clone. Same-repo-name misses a renamed fork. Skip-worktree makes a later fix look clean and aborts a merge.

**Rejected:** Ignore lines in their `.gitignore`. `create_project` on the clone. Asking "ours or foreign?" on every session-less git root. Ungated exclude append (it hides `docs/DECISIONS.md` on sites). `checkpoint.foreign` and the extra URL keys. Skip-worktree. A new trigger.


ADRs for `~/.agents`. The origin allowlist is `BRAIN_REMOTE`. Project work logs decisions in *that* project's `docs/DECISIONS.md`. This file is the brain's own.

## 2026-10-11 — Close slip drops a row once that check has passed

**Decision:** `hooks/close-slip.sh` edits `boot-dashboard/close-slip.txt` after the dashboard has exited. `verify.sh` drops the `ecosystem` row when it passes and replaces that row when it fails. A `setup.sh` that finishes drops the `setup` row and the `ecosystem` row. `clear` on a missing file does nothing. Other rows stay until the next dashboard exit, which still rewrites the whole file.

**Why:** The slip is the boot dashboard's exit note. The 1config panel re-reads it every 120 seconds and on `r`, and it does not re-run the checks. On 2026-10-11 the file still said `fail ecosystem verify FAIL (7)` after `setup.sh` and `verify.sh` had passed, so the panel stayed on warn until someone ran the dashboard again. The panel was right about the file. The file was the stale part.

**Rejected:** A filesystem watcher (the 2026-10-10 vitals ADR already keeps the 120s read). Rewriting the whole slip from verify (that would erase a dots or signing warn verify did not re-check). Writing `CLEAN` when the file is missing (a missing file still means no dashboard exit). Having `r` run the dashboard (network, dots apply, and a second verify on every keypress).

## 2026-10-11 — Boot installs the brain after a fast-forward

**Decision:** When `hooks/brain-sync.sh` fast-forwards `~/.agents` at login, the boot dashboard runs `bash ~/.agents/setup.sh` after the tool-updater wait and before `verify.sh`. The gate is exit 0 plus the hook's `fast-forwarded N` line. Up to date, ahead, dirty, and diverged do not run it. A setup failure is its own row. The dashboard does not run `sync.sh`.

**Why:** The 2026-09-04 decision automated the pull half of `git pull && bash setup.sh` and left the install half for a person. The same boot then ran `verify.sh`, which grades cron copies, the 1config plugin, and the Claude skill links against the tree just pulled. A fast-forward that adds any of those is a guaranteed NOT READY. Login on 2026-10-11 fast-forwarded 27 commits and failed seven checks that `setup.sh` clears. Dots had already written the `firstintegral.1config` bar id. The plugin files only arrive through `setup.sh`.

**Rejected:** Running `setup.sh` on every login (a quiet boot is already installed). Running it before the tool updater (both write `inventory.local.md`). Parsing setup's output to skip the ecosystem `verify.sh` (the 2026-10-04 note already refuses to guess success from text; setup's own verify stays, and the ecosystem row still runs). Calling `sync.sh` from the dashboard (that script publishes, and it re-execs).

## 2026-10-10 — Spend hides today and the section pip

**Decision:** The spend card does not show a today total. Plan windows stay: rolling, weekly, monthly, and the other limit bars. Spend boxes keep the vitals fill and accent edge, and they do not draw the accent pip. Vitals tiles keep the pip.

**Why:** The today box was an extra usage line. The pip read as a vertical bar across each window, including OpenCode rolling and monthly.

**Rejected:** Removing the plan windows. Removing the pip from the vitals tiles.

## 2026-10-10 — Spend boxes use the vitals tile colours

**Decision:** A spend box uses the same colours as a vitals tile. The fill is the foreground at 0.045, or 0.07 when a limit is at 80% or the card has an error. The edge is the accent at 0.28, or 0.8 when that box is hot. An error uses urgent, the same as a failed vital. A short accent pip sits on the left. Figures on the right use the accent, the way CLEAR does. The meter uses the accent, not a gray bar.

**Why:** The spend cards were a gray wash with a gray edge. Next to the vitals tiles they read as a different panel.

**Rejected:** Repainting the vitals tiles to match the old gray spend cards. Making a limit at 80% urgent. Urgent stays for a failed check and for a usage error.

## 2026-10-10 — Spend drops the weekday rows

**Decision:** The spend card does not draw a box per weekday. Each used tool shows one line for today and the 7-day total, then the plan-limit bars, then model boxes when that toggle is on. The collector still counts days so a tool with only a day total still counts as used. Those rows are not drawn.

**Why:** The weekday run was the long part of the card. The totals and the plan windows are the figures that matter.

**Rejected:** Removing the plan-limit bars. Those windows are not named by weekday. Removing the today and 7-day totals.

## 2026-10-10 — Vitals open first

**Policy:** omarchy_panel_open=vitals-at-icon

**Decision:** Every open starts on vitals, still under the bar icon, `centerOnBar` off. Spend is the other segment, key `s`. On the vitals page the limit figure, the quiet toggle, the model toggle, and the limits key are hidden. By model starts off. The ring on that page is a small mark at the left of the verdict line, with short rays clipped to that strip. Each check is one line: name, result, state, two columns.

**Why:** The click is for whether the brain is correct. Spend is still one key away. The tall ray wheel and the three-line tiles pushed the last checks off the card. The limit percent on that page was a usage figure on a page that is not about usage.

**Rejected:** Keeping spend as the page a click opens. Leaving By model on. Keeping the centred wheel. Hiding spend entirely.

## 2026-10-09 — Vitals replace the map

**Decision:** The orbit map is gone (`BrainMap.qml` deleted). `v` opens a vitals board (`g` still lands there). Spend stays the view a click opens, under the icon, same card size. Each tile is one local check with a state of ok, warn, or fail, and a short result that is not a path. The checks are the checkout files, a clean tree, `origin` listed in `BRAIN_REMOTE`, local `HEAD` against `origin/main` with no fetch, the three rules symlinks, `permissions.json`, the hook scripts, the scaffolds, the boot slip, both installed cron guards, the boot autostart file, `claude` / `grok` / `opencode`, TeX, Lean, commit signing, and whether the installed plugin copy matches. Any fail makes the verdict `fault` and pulses the bar dot. Any warn, with no fail, is `warn` and does not pulse. The ring sits in rays that animate only while this view is open. Colours stay on the theme. Urgent is the fault colour.

**Why:** The map named the parts of the repo and did not say whether they were true on this machine. The header already had commit, link count, and tool count. The rest of "is the brain correct" was a `verify.sh` run, not something the bar could show.

**Rejected:** A usage-only panel. Keeping the map beside the tiles. Treating a dirty tree or a missing boot slip as a fault. Fetching `origin` on the refresh timer. Printing paths, remote URLs, or the signing key. Spinning the rays while the panel is closed or while spend is showing.

## 2026-10-09 — Model toggle, lighter spend boxes

**Decision:** Spend has a second toggle beside the quiet one, labelled "By model". It starts on. `m` is the same switch. Off, the model boxes drop out of every tool card and the limits and the week stay. The tool boxes, and the boxes inside them, use a lower fill and a softer border so the card reads lighter.

**Why:** The model list is the long part of Grok and OpenCode. It should be one click away, not a second screen. The first box fill was heavy enough to look like a slab on the dark panel.

**Rejected:** A per-card model toggle. Hiding models until the first click, which would undo the breakdown that the boxes were added for.

## 2026-10-09 — Spend boxes, six tools, quiet ones hidden

**Decision:** The spend view uses the proportional face for words and monospace for figures, at the shell heading and title sizes, with no small-caps. Each used tool is a bordered box. Each limit, each day, and each model is a bordered box inside it. The roster is Claude, Grok, OpenAI, OpenCode, Codex, and Cursor, with used tools first. A tool counts as used when it has tokens, a plan window, a model row, or a day with a count. The others stay off the list until `a` or the button shows them at the end, as a short box. No ledger and no install says "Not on this machine". An install with no ledger we can read says "No usage record on this machine". A ledger that is empty says "No usage this week", unless the record already has a status. OpenAI has neither an install nor a ledger here. Cursor has the `cursor-agent` binary and no ledger, so it takes the middle sentence. Neither card invents a number. An Omarchy usage file outside the roster is dropped.

**Why:** One mono run of rows, with letter-spaced small-caps, made the week and the model list hard to separate. The fireworks record is empty on this machine and is not one of the tools that should sit on the card. A tool that is not installed should not take a full usage card, and it should not disappear from the roster either.

**Rejected:** Leaving every Omarchy usage file on the card. Hiding OpenAI and Cursor completely, so a later install would need a code change before the card could name them. Inventing a zero-usage chart for a tool that has no ledger. Keeping small-caps and only raising the pixel size again.

The roster list in this entry is superseded by the 2026-10-12 Grok Bot ADR. The rest of this decision stands.

## 2026-10-09 — OpenCode Go windows, larger type, smaller ring

**Decision:** The OpenCode card leads with the Go plan from `GET https://opencode.ai/zen/go/v1/usage`: rolling, weekly, and monthly, each with a percent, a bar, and a reset. Rolling at 0% says "Starts on first use". The key already in `auth.json` is sent as a bearer header and is not stored in the ten-minute cache. Local day and model rows stay under those three bars. The request uses a curl user agent because Cloudflare rejects Python's default client. Panel type moves up one step (caption to body-small, body-small to body, body to subtitle) and the wide letter-spacing comes in. The bar ring draws at `Style.bar.iconCanvas` instead of 72% of the icon slot.

**Why:** The console overview is those three windows. Local step dollars are this machine only, so they never matched the page. The page's `$44.90` credit balance is the Zen wallet. `GET /zen/v1/balance` is 404, and that balance is not on the Go usage route. The old caption size plus letter-spacing was hard to read. The ring was larger than the other bar icons.

**Rejected:** Scraping the console session cookie for the dollar balance. Inventing a credit figure. Leaving the Go read for the `u` key only, so the card stayed empty until that key. Polling the plan on every timer tick.

## 2026-10-09 — Ring only on the bar, open week for OpenCode

**Decision:** The bar face is the ring and nothing else. The hottest plan stays in the tooltip and in the panel header. The card is about 640 by 820. The map drops the square grid, the scanlines, the tick ring, the corner brackets, and the boxed part list. Part names sit on the orbit with clear space, and the list under the map is plain lines. OpenCode spend is seven day rows (today first in the label, oldest day at the top of the run-up) plus one row per model. Each row is a name, a bar scaled to the busiest day or model, and the tokens and dollars on the right. Limit rows for the other tools use the same shape: label, percent, bar, time until reset.

The width sentence above is superseded by "2026-10-13 — Card cap is 760". The rest stands.

**Why:** `Grok 42%` beside the ring, and a second `1config` label, made the icon hard to read. The 18 px grid and the stacked boxes crowded the map. OpenCode had the numbers, but they were one caption line, so the week did not read. Omarchy's agents panel already shows a week as rows with the figure on the right. OpenCode has no plan percent on disk. The day rows are that same picture, drawn from `step-finish`.

**Rejected:** Putting the word `1config` back on the bar. Keeping the grid at a wider pitch. Calling `opencode stats` on the timer. Inventing an OpenCode plan percent.

## 2026-10-09 — Ring mark, plain bar name, OpenCode step cost

**Decision:** The mark is one circle, the numeral 1, and three nodes. It is drawn in the bar and the panel header (`RingMark.qml`, theme colour) and shipped as `logo.svg` for the GitHub README. OpenCode usage is the sum of `step-finish` parts in the local database (tokens and dollars) over today and 7 days, which is what `opencode stats` reads. Session rollups stay only as a fallback when that table is absent. The bar-text half (a name and a percent on the face) and the 560 by 720 card are replaced by the ADR above, "Ring only on the bar, open week for OpenCode".

**Why:** `1c G 42%` did not say which tool or what the mark was. A session's token columns cover the whole session, so a 7-day filter on `time_updated` counts old turns and misses cost. The step rows are the usage.

**Rejected:** A picture of a piece of jewellery. Letter codes on the bar. Calling `opencode stats` on the timer (it is a full process; the database read is the same numbers).

## 2026-10-09 — 1config panel opens on spend, under the icon

**Policy:** omarchy_panel_open superseded-by 2026-10-10 — Vitals open first

**Decision:** The card is about 440 by 560 and anchors under the `1c` bar icon. `centerOnBar` stays off. Every open starts on the spend list. `g` still opens the map, stacked above a short explanation because the card is no longer wide enough for a side-by-side pane. Numerals in the header use the body size so the row fits.

**Why:** The centred 1400 by 950 map covered the desktop. The icon is on the right of the bar. Spend is what the click is for. The map stays one key away.

**Rejected:** Keeping the centred card and only changing the default tab. A usage-only panel with the map removed.

## 2026-10-09 — Open panel is the brain HUD; the bar id ships in omarchy-dots

**Policy:** omarchy_bar_id=packed-in-omarchy-dots

**Decision:** The open panel is a brain HUD of this repo, using the design language in `~/Projects/skills/brain-hud-design` (theme colours, thin accent frame, grid, scanlines, corner brackets, sweep only while the map is open, small-caps). The map is centre 1config, orbit Rules, Install, Permissions, Hooks, Scaffolds, Usage. The side pane says what the repo is. Spend stays on the bar face and on the spend view. The centred 1400 by 950 card and the map-as-default are replaced by the ADR above (`omarchy_panel_open=usage-at-icon`). The collector adds a path-free checkout snapshot (short commit, branch, dirty, three symlink checks, three tools on `PATH`, boot slip clean or not). The live bar layout, including `firstintegral.1config` and `brwsk.brain`, is packed in omarchy-dots `omarchy/shell.json`. Plugin files stay in this repo. omarchy-dots still does not install them.

**Why:** The first panel was only usage cards. The bar should still answer "how much did the tools spend", and opening it should answer "what is 1config". Packing the bar id is what stops login sync from classifying `shell.json` as a local edit. Copying the plugin into the dots repo would make a second source for the same QML.

**Rejected:** Vendoring the QML into omarchy-dots. Leaving the panel as usage cards only. Leaving `shell.json` as a permanent local edit. A provider call on the sweep timer.

## 2026-10-09 — 1config ships its own Omarchy usage plugin

**Decision:** `omarchy-plugin/firstintegral.1config/` is part of this repo. `setup.sh` copies it into `~/.config/omarchy/plugins/firstintegral.1config/` when that directory's parent exists, and inserts the widget id into the live `shell.json` right section if it is absent. The collector reads Omarchy's existing usage records (Claude, Codex, Fireworks), Grok's local session ledger and last credits snapshot, and OpenCode's local sqlite database. The refresh timer does not call a provider. Panel key `u` may run `omarchy-agent-usage-update --limits-only`. Ubuntu skips the copy. The widget is not `brwsk.brain`.

**Why:** NixFred's Burn Bar (`github:nixfred/burnbar`) and Infomarchy (`github:nixfred/infomarchy`) are the Omarchy plugins that put this machine's AI usage on the desktop. Burn Bar is a large cockpit (pace advice, local GPU, Jetson ssh) and a separate project. Omarchy's own `omarchy.agents` widget already draws Claude, Codex, and Fireworks, and it does not read Grok or OpenCode ledgers. 1config is the thing that ties those three tools together, so the bar widget belongs in this repo and only adds the reads Omarchy does not do. Copying Burn Bar in would freeze someone else's UI and its network behavior inside the brain.

**Rejected:** `omarchy plugin add` of burnbar or infomarchy as the 1config answer. Vendoring either repo. A provider call on the timer. Putting the plugin files in omarchy-dots. Reusing the `brwsk.brain` id. The bar-id half of the earlier rejection (leave `shell.json` as a local edit) is replaced by the ADR above: the id is packed, the files stay here.

## 2026-10-09 — Claude reads project AGENTS.md; the hook is a fallback

**Decision:** Keep `hooks/load-project-agents.sh`, and make it print nothing when Claude Code will load the project `AGENTS.md` itself. That is Claude 2.1.277 or newer, instruction mode unset or `claude-md-or-agents-md`, and no `CLAUDE.md`, `.claude/CLAUDE.md`, or `CLAUDE.local.md` in the working directory or a parent. `~/.claude/CLAUDE.md` is excluded from that check. Mode `claude-md-and-agents-md` also loads the file, so the hook stays quiet. The hook still prints for an older or unknown Claude, for mode `claude-md` or `managed-only` or any unknown mode, and for the default mode when a suppressing file is present. The user symlink stays. No line cap and no context-percent meter on `AGENTS.md`. The Omarchy skill stays out of this file. The rules file stays one file.

**Why:** On 2.1.295 the native reader and the SessionStart hook both delivered the same project file, and the two copies are not deduped. A project `CLAUDE.md` makes the native reader ignore `AGENTS.md`, so deleting the hook would drop project rules there and on Claude before 2.1.277. The file is about 1.4% of a 1,000,000-token window, under the 3% headroom that closed the line-cap debate. The Omarchy skill is already discovered by all three tools. A side file the model might open is not loaded by any of them.

**Rejected:** Deleting the hook. A version check with no suppressor check. Pasting the Omarchy skill into `AGENTS.md`. Splitting the rules file into on-demand markdown. A verify failure at 3% of the window.

## 2026-10-09 — Oracles, policy keys, kill tokens, brain checkpoint refuse

**Decision:** Four mechanical laws. No line cap on `AGENTS.md`.

1. `hooks/rule-oracles.sh` is the executable form of the `create_project` path rule and of the ban on hooks reading `session_transcript.md`. `verify.sh` runs it.
2. A keyed fact in this file is a `**Policy:**` line. One active `key=value`. A replaced value is `key superseded-by <heading>`. `verify.sh` fails on a second active value or a missing heading. Whole headings stay, because one ADR can mix live and dead facts.
3. Retired names live in `hooks/kill-tokens.deny`. `merge-strays.sh` will not append a section that contains one; the stray stays. `verify.sh` fails if a token appears in the prompt or the templates. A gitignore sample may still name a retired path so new projects keep ignoring it.
4. `checkpoint.sh` exits 22 on this checkout, before git. `sync.sh` remains the publisher of the brain.

**Why:** A phrase check does not compute the path rule. Two live ADRs assigned opposite values to the same fact. The stray merger can paste a killed name back into the prompt. `checkpoint.sh` would commit and push this repo without running `verify.sh`.

**Rejected:** A line cap on `AGENTS.md` (still under debate; a share of the context window is the candidate, not a line count). An LLM judge inside `verify.sh`. Marking an entire mixed ADR superseded. A `session_compact.md` for the brain.

## 2026-10-04 — Boot dashboard keeps sync exit codes

**Decision:** `check_brain_sync` and `check_dots_sync` store `$?` from the hook itself. Exit 5 from `omarchy-dots/sync.sh` is shown as that script's own last line (a live file was edited). The README no longer mentions `apply.sh --no-pkg` or an opentabletdriver row.

**Why:** Both checks were `out="$(...)" || true` then `rc=$?`. The dashboard is `set -u` only, so `|| true` is not what keeps it alive. It makes `$?` always 0. A failed dots sync painted a green check and wrote `CLEAN`. The 2026-10-04 false green row was a different bug (the dots script re-execs itself now), but the next real failure would have been hidden the same way. Exit 5's text still said opentabletdriver, which `sync.sh` does not use.

**Rejected:** Parsing the output text to guess success. Re-running `sync.sh` from the dashboard after a fast-forward (the script re-execs; the caller is the wrong place).

## 2026-09-29 — Boot dashboard writes a close slip

**Decision:** On exit, `dashboard.sh` overwrites `~/.agents/boot-dashboard/close-slip.txt`. One line per warn or fail that is not the tool-updates row, words as shown. No such row writes the single word `CLEAN`. The file is gitignored. A missing file means this dashboard has not exited since the slip existed.

**Why:** The window is gone after ENTER. Deleting the file on a clean close looks the same as a dashboard that never ran. Tool updates already live in `update-apps.log`, so that row is omitted.

**Rejected:** Deleting the file when clean. A second terminal or a tail of the updater log. Recording ok and skip rows.

## 2026-09-29 — This tree is 1config

**Decision:** Canonical `AGENTS.md` opens with the name. This checkout is the GitHub repo `FirstIntegral/1config`. On this machine that checkout is `~/.agents/`. "Global brain", "the brain", and `global_brain_update` mean that same repo. `SETUP.md` carries the same paragraph. `verify.sh` fails if either file drops `This tree is **1config**`.

**Why:** The rules file said "this repo" and "the brain" and never said the GitHub name in the text every session loads. `SETUP.md`, `LICENSE`, and the figure already said 1config. An agent then went looking for what 1config was.

**Rejected:** Leaving the name only in `SETUP.md` or the figure. A second identity file. Tool-local copies of the sentence.

## 2026-09-29 — Digit refuse is the default gate on a new paper

**Decision:** After latexmk, a new paper's `build.sh` runs `hooks/digit-refuse.sh`. A measurement token in prose must already appear, character for character, in a tabular or a caption of that paper. `digit-refuse.deny` lists tokens that must not be typeset at all. `\TODO{...}` is not a claim. A bare integer in the deny file, or any fuzzy / near / LLM / repo-wide flag, exits 2 and writes nothing. A clean check is silent. A miss prints `file:line` and fails the build. Scope defaults to the whole paper. Existing papers are not backfilled.

**Why:** On 2026-09-12 a leftover counter billed 2 evals where the method spent 6, rescue took about 45% of the budget instead of the reserved sixth, and the headline `118/135` (and `121/135`) was repeated as the result. The corrected table is `100/135`. The prose and the buggy table had agreed, so a later sentence can still carry the dead token. The gate is the build, not a widget, because that is the minute a digit ships.

**Rejected:** A glass claim board. A fuzzy match that would accept `100/136` because `100/135` is close. Searching the whole repo for the digit. Backfilling every existing `build.sh`. Treating a caption protocol line (n, seeds, budget) as prose that must be repeated inside the grid. Equating `1.20\times 10^{4}` with `12040`.

## 2026-09-27 — Opinionated default is on

**Policy:** bash_without_prompt=true
**Policy:** caveman=full

**Decision:** Clones get this config. `bash_without_prompt` is true in `permissions.json`. Caveman is always on (full) in `AGENTS.md`. This machine has no `local.json`. That file stays a gitignored opt-out (`false` / `off`) for someone who rejects the default. `setup.sh` still merges it when it exists, into the live tools only.

**Why:** The repo is opinionated. Shipping the safe default in git and the real default in a private file made GitHub and this machine disagree. Autonomy and caveman are the direction. Red lines still wait for a yes.

**Rejected:** Leaving the committed Bash flag false. Keeping caveman off unless a private file turns it on.

## 2026-09-27 — Public adoption: license, git author, red lines, local overlay, one remote

**Policy:** bash_without_prompt superseded-by 2026-09-27 — Opinionated default is on
**Policy:** caveman superseded-by 2026-09-27 — Opinionated default is on
**Policy:** paper_author=git-config

Item (4) below, and the claim that this machine keeps autonomy and caveman via `local.json`, are historical. The live bash flag and caveman level are the Opinionated default ADR. License, git author, red lines, and `BRAIN_REMOTE` in this ADR stay live.

**Decision:** Five changes so a stranger can take this repo. (1) MIT license. The copyright notice names Brusk Kawa Abdalla and `github:FirstIntegral/1config`; keeping that notice is the credit, including for commercial use. (2) Paper author and contact come from `git config user.name` and `user.email`. The template no longer carries a personal email. (3) Red lines live in `AGENTS.md`: destructive acts and anything that leaves the machine wait for an explicit yes even when Bash autonomy is on. (4) Committed `bash_without_prompt` is false and caveman is off. Gitignored `local.json` may set either. `setup.sh` merges the Bash key into the live tools only. (5) `sync.sh`, `verify.sh`, and boot sync read allowed origins from `BRAIN_REMOTE`. A fork edits that file.

**Why:** The behavior rules were already the adoptable part. The blockers were a missing license, a personal name baked into every session, safety confirms that lived outside the shared file, taste shipped as the only durable default, and the GitHub URL copied through the scripts. This machine keeps autonomy and caveman via `local.json`, which upstream does not own.

**Rejected:** A custom "say my name in your README" license. Leaving autonomy on in the committed json. Splitting voice into a second file. Hardcoding the remote in each script and telling forks to hunt the copies.

## 2026-09-27 — Three OpenClaw habits in, three layouts out

**Decision:** Steal three habits. (1) A herd post that only agrees is noise; a recant, a kill, or a new measurement is a post. (2) Before a new tool, script, or service, look for a maintained one; build custom only when that one is dead, unsafe, or the user asked for custom. (3) A required file that is absent is said out loud; do not invent its contents. Refuse three layouts: no `SOUL.md` / `USER.md` / `IDENTITY.md`; no agent-readable daily diary; no personal heartbeat. Text lives in `AGENTS.md` (`## Herd boards`, `## Kept out`, During work) and `SETUP.md` §5f plus the during-work rule. `verify.sh` checks the phrases in both files.

**Why:** The useful half of that layout was already here under other names (one rules file, caveman as voice, private transcript, machine heartbeat). Round 11 burned seats repeating a fact already on the wall, and a missing graveyard must not be invented. The preflight was practiced sometimes and unwritten. The three refusals would fight injection, transcript privacy, and the heartbeat this machine already runs.

**Rejected:** Copying the extra Markdown files. An agent-readable `memory/YYYY-MM-DD.md`. A social ping for mail, calendar, or hours of silence. Leaving the refusals unwritten.

## 2026-09-27 — Herd boards are a standing rule

**Decision:** A crowd of talking agents uses one append-only flocked wall, waves so later seats can read earlier posts, public recants, a parseable last line, and one coder only after a mechanical lock. Argument waves do not run the official seeds. Text lives in `AGENTS.md` (`## Herd boards`) and `SETUP.md` §5f. `verify.sh` checks the heading in both.

**Why:** Repeated across projects. Parallel seats cannot see each other, so a single blast is not a conversation. Honesty instructions produced blunt, sourced kills. Unrestricted official-seed runs made the later table a reproduction. The rule stays short because this file loads into every session.

**Rejected:** A per-project-only note. A long sociology section. Raising the live cap so every seat starts together. Personal-abuse as a goal.

## 2026-09-16 — Lean `docs/paper/lean/` is default on new writepaper scaffolds

**Policy:** lean_scaffold=default

**Decision:** First `writepaper_project` copies `paper-template/lean/` with `main.tex` / `build.sh` / `figures/`. New papers get a Lean project by default. Existing `docs/paper/` trees without `lean/` stay grandfathered (not backfilled). Do not overwrite a paper's existing Lean files.

**Why:** User wants Lean present the moment a new paper is scaffolded, not as a later copy step. The kernel-check still only runs because `build.sh` sees `lean/`. Fidelity caveat unchanged: `lake` green is not a proof the LaTeX sentence matches.

**Rejected:** Silent backfill of Darboux / other in-flight papers. Making Mathlib the template default. Treating `template_sanity` as a paper theorem.

## 2026-09-16 — Lean 4 opt-in kernel-check for papers (P0)

**Policy:** lean_scaffold superseded-by 2026-09-16 — Lean `docs/paper/lean/` is default on new writepaper scaffolds

The sentence below that copies `lean/` only when a theorem is being formalized is historical. New papers copy `lean/` by default. The rest of this ADR stays live: no Mathlib in the template, `install-elan.sh` as the install path, `lake build` when `lean/` exists, and `statement-fidelity unmeasured` until a mechanical crosswalk exists.

**Decision:** Add Lean 4 as an opt-in paper kernel-check. Template `paper-template/lean/` is core Lean only (pinned `leanprover/lean4:v4.34.0`, no Mathlib). `writepaper_project` copies `lean/` only when a theorem is being formalized. Existing papers are grandfathered. `setup.sh` probes `elan` non-fatally like TeX and never installs it. Install path is `hooks/install-elan.sh` (official tarball, then run the binary — never `curl | sh`). `build.sh` runs `lake build` when `lean/` exists; missing lake skips; type errors fail. Verified count is `n/m kernel-checked Lean statements`. `lake` green is not fidelity to the LaTeX sentence — Gaps must say `statement-fidelity unmeasured` until a mechanical xwalk exists.

**Why:** Kernel is the right judge of *Lean proofs*. It cannot see LaTeX. Forcing Lean on every `amsthm` paper would tax Vigil/sites/trading papers and freeze Darboux trees as illegal. Mathlib in the template would make `verify.sh` a multi-GB download. The conversion protocol (parts list → pedantic Lean → compiled-signature diff, or Lean-first statements) is the actual anti-wrong-theorem layer and is deferred to P1/P2.

**Rejected:** Landing the full xwalk/lock/probes/dual-formalizer stack in the same turn. Mathlib-on by default in the template. HARD RULE that every `amsthm` paper must have a Lean mirror. `litex` as a Lean-in-LaTeX SSOT (the named tool is a different language). Distro/AUR Lean. `curl | sh` elan-init. Pinning `stable`/`nightly` or stale 4.32. Claiming “paper theorems are kernel-verified.” leanlab (unrelated PyPI tool). Human sign-off as a same-turn writepaper gate.

## 2026-09-05 Deny `rm -rf` is exact `/` `~` `$HOME`, not a glob under them

**Decision:** Drop `Bash(rm -rf /*)`, `Bash(rm -rf ~/*)`, `Bash(rm -rf $HOME/*)` from canonical `permissions.json`. Keep exact `Bash(rm -rf /)`, `Bash(rm -rf ~)`, `Bash(rm -rf $HOME)`.

**Why:** All three matchers treat `*` as a glob. OpenCode last-match then denies `rm -rf ~/.config/protonmail` and `rm -rf /home/brwsk/.config/protonmail` even after Vigil **Y allow once** (screenshot 2026-09-05). The rules were meant to block wiping `/` or `$HOME`, not every recursive delete under them. Vigil's rm-root classifier (0.6.1) owns `rm -rf /*` / `~/*` / `$HOME/*` as exact-root wipes.

**Rejected:** Escaping the star (`/\*`) — Grok/Claude/OpenCode glob syntax is not the same, and a missed escape would re-break every `rm -rf /…`. Leaving the globs and telling the human to use `mv` (that was the workaround, not the fix).

## 2026-09-04 — Boot dashboard self-syncs the brain from 1config

**Decision:** New hook `hooks/brain-sync.sh`, run by the boot dashboard right after the network check. It fetches `origin/main` and, when local `~/.agents` is behind `github:FirstIntegral/1config`, fast-forwards to match the repo. The dashboard surfaces the result as a row (`ok` up-to-date/ff'd, `warn` fetch-failed/ahead/dirty, `fail` divergence).

**Why:** A box that has been off for a while boots with a stale brain and no way to know it; previously `git pull && bash setup.sh` was a manual step that only happened when the user remembered. Local should follow the repo by default.

**Safety constraints (hard):** fast-forward only (`git merge --ff-only`); remote must validate to `FirstIntegral/1config` (never a fork / stale URL); never pulls over uncommitted edits or unpushed commits; ssh `BatchMode=yes` + time-bounded fetch so boot never hangs on a passphrase prompt. Divergence/dirty/behind-with-edits are surfaced, never silently rewritten.

**Rejected:** A `git pull` (non-ff merge could rewrite local commits). `git reset --hard origin/main` (destroys local work). A `@reboot` cron job instead of the dashboard (no human-visible row; dashboard already runs at login). Running it before the network check (would false-warn offline every cold boot).

## 2026-09-03 — Omit ask fan-out while `bash_without_prompt` is true

**Decision:** When `bash_without_prompt` is true, `setup.sh` writes empty ask buckets to Claude and Grok, and skips ask patterns in OpenCode `permission.bash`. Deny still fans out. Canonical `permissions.json` still lists the ask rules (restore-gate when the flag flips).

**Why:** OpenCode last-match: `"git push": "ask"` after `"*": "allow"` re-prompted `git push 2>&1 | tail -5; git status; git rev-parse HEAD` (screenshot 2026-09-03, OpenCode 1.10/1.18). Grok always-approve still honors shell `ask` rules (Grok permissions docs). Claude `bypassPermissions` already skipped them. Policy since 2026-08-29 is no generic git-push prompt; live configs did not match.

**Rejected:** Moving `"*": "allow"` after the ask keys (works, but leaves dead ask rules that look like they still prompt). Converting ask → allow (would keep `git push` silent even after a TUI mode flip). Leaving ask in OpenCode as "best-effort" (they are not best-effort — last-match makes them win).

## 2026-08-29 — Full Bash autonomy (`bash_without_prompt: true`)

**Policy:** bash_without_prompt superseded-by 2026-09-27 — Opinionated default is on

The flag value below still matches the live value. The active Policy line lives on the Opinionated default ADR so the key has one home.

**Decision:** All three tools run without Bash permission prompts. Claude `bypassPermissions`, Grok `always-approve`, OpenCode `permission.bash["*"] = allow`.

**Why:** Claude's allowlist cannot remove hard-coded safety prompts (`cd`+write, `cd`+git / untrusted hooks, some parse verdicts). The only switch that actually kills them is `bypassPermissions`. The user chose that 2026-08-29.

**Cost:** Claude ask/deny lists become best-effort (bypass skips checks). Generic `git push` no longer prompts. This is **not** a default most people want.

**Flip:** `permissions.json` → `"bash_without_prompt": false`, then `bash ~/.agents/setup.sh`. Documented in `README.md` on purpose so forks see it.

**Rejected:** Leaving Claude on `acceptEdits` and expanding the allowlist. Empirically insufficient.

**Follow-up 2026-09-03:** ask rules were still fanned out; OpenCode last-match re-prompted `git push`. See the omit-ask ADR above.

## 2026-09-02 — Git signs via `gpg-git.sh`, never pinentry GUI

**Decision:** `setup.sh` sets `git config --global gpg.program` to `hooks/gpg-git.sh`. The wrapper calls `gpg --batch --pinentry-mode loopback`, and on cache miss runs `gpg-agent-unlock.sh` then retries. Boot dashboard unlocks GPG **before** tool-update / verify.

**Why:** Keyring unlock already worked, but git still invoked `pinentry-gnome3` when the agent cache was cold (first commit of a session, or a test `git commit` inheriting global `commit.gpgsign`). That is the "enter the GPG password" dialog. Dashboard used to unlock last, after minutes of updater wait.

**Rejected:** `pinentry-mode loopback` in `gpg.conf` (would also strip GUI from encrypt/decrypt). Leaving git on stock gpg and hoping the dashboard races win.

## 2026-08-29 — Dedicated `gpg-signing` keyring collection

**Decision:** Store the GPG passphrase in a gnome-keyring collection labelled `gpg-signing` (empty master, autologin-safe), not in the default collection. Unlock scans bricked on-disk `.keyring` files and restocks.

**Why:** gnome-keyring 50 cannot reload an unencrypted default keyring after any item's `secret=` contains a raw newline (Proton JSON, etc.). Journal: `invalid or unrecognized format`. SearchItems then empty even though the GPG item is still in the file. A one-item collection does not pick up those secrets.

**Rejected:** Sharing the default collection; calling `Service.Unlock` (GUI prompt); encrypting the collection with the login password (autologin has none).

## 2026-08-29 — Omarchy + Ubuntu, inventory is machine-local

**Decision:** The same clone + `setup.sh` must work on Omarchy (Arch) and Ubuntu (Debian), fresh or `git pull` on an existing box. Live grok/claude/opencode versions live in gitignored `inventory.local.md`, not in `SETUP.md`. GPG key id comes from `git config --global user.signingkey` / `$GPG_SIGNING_KEY`, never a hardcoded key from another machine.

**Why:** Pinning versions in `SETUP.md` made Ubuntu fail verify after pulling Omarchy's table (and would dirty git the other way). Hardcoding `95FBA6E0AA245342` made a second machine unlock the wrong key. `setup.sh` prints the distro-correct package line and does not run `apt`/`pacman`.

**Rejected:** Auto-installing packages from setup.sh; keeping the version table in the spec; a default fallback key id.

## 2026-09-01 — Inventory: login PATH, then vendor-dir fallback

**Decision:** `inventory.local.md` resolves each CLI with (1) login shell `command -v`, then (2) executable files in `~/.opencode/bin`, `~/.grok/bin`, `~/.local/bin`. `mise_managed()` in the updater stays (1) only. No `~/.local/bin` symlink, no `.bashrc`/`.profile` edits. A missing command is `unknown`/`missing`; stderr is never a version string.

**Why:** Official OpenCode (and Grok) installers put the binary in a vendor dir and prepend that dir in `.bashrc`. Ubuntu `.bashrc` returns immediately for non-interactive shells (`case $-` interactive-guard), and inventory probes with `env -i bash -lc`, so Ubuntu reported OpenCode missing and stuffed `command not found` into the version cell even though `~/.opencode/bin/opencode` existed and the updater already had that dir on its own PATH. Omarchy may install the same tools via mise; those shims show up in step (1) and must keep winning, or the updater would CDN-upgrade a shadowed leftover vendor binary.

**Rejected:** Unconditional `~/.local/bin/opencode` symlink (shadows mise on Omarchy). Teaching `setup.sh` to edit the user's `.profile` (1config does not own dotfiles; public forks would inherit that). Putting vendor dirs into `mise_managed()` (would treat a leftover vendor copy as "the" tool and skip or fight mise).

## Standing — No AI attribution; never bypass signing

Commits and PRs are the user's. `Co-Authored-By: Claude` and "Generated with …" are forbidden. `--no-gpg-sign` is forbidden. Recorded in `AGENTS.md` as HARD RULEs.

## Standing — `create_project` / `checkpoint_project` never publish

Neither trigger runs `git init`, `git remote add`, or `gh repo create`. A project without a repo or remote is a deliberate state. Checkpointing is note-taking, not a release.

## Standing — Tool-internal memory off

Claude project `memory/` dirs are DISABLED stubs. Grok `[memory] enabled = false`. Durable facts go to markdown. Cron guards wipe residue.

## Standing — Papers are LaTeX, no bibliography

`writepaper_project` assumes `texlive-full` (Ubuntu) or `texlive-meta` (Omarchy). No `\cite`, no `refs.bib`. Author block comes from `git config --global user.name` and `user.email`. An empty value means stop and ask.

## 2026-09-09 — Default `create_project` root

Simple `create_project <name>` commands resolve to `~/Projects/<name>`. Explicit paths remain supported. This prevents project placement from depending on whichever directory a tool happened to start in. The previous behavior was ambiguous and placed `infomarchy_design` directly under `$HOME`; that project was moved to `~/Projects/infomarchy_design`. No git repository or remote is created.

## 2026-10-09 — Reusable design skills live in ~/Projects/skills

**Decision:** Removed `~/.agents/skills/ambient-operations-design`. Reusable design skills (ambient-operations-design, brain-hud-design) live in `~/Projects/skills/<name>/SKILL.md`. `~/.agents/skills/` stays machine-local for tool/desktop skills (omarchy, diagnose-crash, vigil).

**Why:** One home for design skills; the global copy was an unused duplicate (only announced, never referenced by a project).

**Rejected:** Keeping identical copies in three places.

## 2026-10-10 — Boot dashboard exit 5 lists the diverged files, not just "resolve by hand"

**Decision:** `check_dots_sync` exit 5 no longer shows sync.sh's bare last line. The row counts the diverged live files; up to three follow as indented sub-lines with their tag (`(local edit)` / `(changed on both sides)`), then both ways out (`keep:` copy them into `~/Projects/omarchy-dots` and push; `force:` run `apply.sh`), plus the missing/incoming waiting note when present. Exit 2/3 each get one hint line. Sub-lines (`note()`) are display-only — the close slip keeps the row line.

**Why:** Login only surfaces the dashboard. The old row kept the last `dots-sync:` line, which is "nothing applied — resolve by hand:" — the file list and the keep/force instructions were dropped, so the user had to run sync.sh by hand to learn which file and what to do.

**Rejected:** Dumping sync.sh's raw multiline output into the row. Writing the file list into close-slip.txt (the slip is one line per row by design, and the README documents that shape).

## 2026-10-10 — Vitals tiles with detail open on click; the slip names the file

**Decision:** The plugin's vitals tiles carry an optional `more` array (`moreNote` for context) from `usage.py`. Boot slip fills it with the close-slip lines (sanitised, 8 max); a dirty Work tree fills it with its `git status --porcelain` lines (10 max, no `@`). A tile with `more` shows `›`, brightens on hover, and click opens a detail layer inside the card (`esc` or a click closes it; `Vitals.qml` signal → `Panel.qml` `detailOpen`). The omarchy-dots exit-5 row now names the first diverged file (`1 edited: hypr/bindings.lua — not applied`, relative to `~/.config`), so the close slip — and therefore the Boot slip tile — carries a path, not just the count.

**Why:** Login only surfaces the panel; the slip line "nothing applied — resolve by hand:" named neither file nor fix. The detail overlay answers "what is the problem" without a terminal, and the same for a dirty brain checkout.

**Rejected:** Running `sync.sh` from the panel (network at click time, duplicates the dashboard). A filesystem watcher on close-slip.txt (the 120s collector refresh is enough). Printing absolute home paths in slip lines (first-file form stays relative).

## 2026-10-10 — On-demand process skills tracked in ~/.agents/skills

**Policy:** process_skills_home=tracked-in-agents-skills

**Decision:** Adopt five skills from obra/superpowers @ `8ca22dba` (MIT, Jesse Vincent), trimmed of `superpowers:*` cross-refs and Claude-only names: systematic-debugging, verification-before-completion, receiving-code-review, requesting-code-review, writing-plans. They live in `~/.agents/skills/<name>/` and are tracked through `skills/*` plus one `!skills/<name>/` line each; omarchy, diagnose-crash and vigil stay untracked. Grok and OpenCode read the dir natively; `setup.sh` symlinks each tracked skill into `~/.claude/skills/`; `verify.sh` checks all of it. requesting-code-review triggers only before merging or calling a substantial change done. writing-plans saves to `docs/plans/`, which is committed. Updates are manual: re-diff at a new upstream SHA and update `UPSTREAM.md`.

**Why:** Debugging, verification, review and planning discipline in every tool without growing the always-loaded AGENTS.md. Supersedes the "machine-local only" half of the 2026-10-09 skills ADR; design skills still live in `~/Projects/skills/`.

**Rejected:** using-superpowers and its session-start hook (always loaded); brainstorming (fires on all creative work, hard approval gate); writing-skills (depends on the TDD skill, 681 lines); anthropics skill-creator (Apache-2.0, eval tooling); vendoring the whole plugin; 1config linking omarchy and vigil into Claude; gitignoring `docs/plans/`.

## 2026-10-10 — Skills follow-up: trims in UPSTREAM.md, OpenCode check, rules line

**Decision:** Each `skills/<name>/UPSTREAM.md` lists its own trims (it pointed at a proposal file outside the repo). `verify.sh` checked OpenCode discovery with `opencode debug skill` (OpenCode 2.x removed that command; 2.x uses the 2026-10-14 entry, 1.x uses the 2026-10-16 entry). Grok has no listing command and is checked only through the shared dir (SETUP.md §4). `AGENTS.md` gets two short lines: skills wiring under tri-tool parity and the skills home under `global_brain_update` step 2. The figure shows the tracked skills.

**Why:** Tri-tool parity requires a verify check per tool. A pointer to a file outside the repo breaks on every other clone.

**Rejected:** A full skills section in `AGENTS.md` (always loaded; README and SETUP already hold the detail).

## 2026-10-12 — Grok `creditUsagePercent` stays on a 0–100 scale

**Decision:** The 1config spend card reads Grok's `creditUsagePercent` as a percent already. `1.0` is 1% used. Values in `(0, 1]` are not rescaled.

**Why:** The weekly snapshot after the 2026-10-11 reset was `1.0`, and the old `(0, 1]` multiply painted that as 100%. Earlier readings in the same log were `21`, `24`, `25`, `26`, `49`, `50` — already percents. The fraction guess never matched a real line.

**Rejected:** Treating only `1.0` as a percent and still multiplying `(0, 1)`. A `0.4` reading is 0.4% on this field.

## 2026-10-12 — Grok Bot weekly usage on the spend card

**Decision:** The spend roster adds Grok Bot after Grok. The card reads the newest `weekly-usage.cache` slice in `~/.config/Grok Bot/sand-client-persistence` and no other blob there. `percentUsed` is already a percent on 0–100. The row is Weekly. On demand is a second row only when that cache has `usedCents` and a positive `limitCents`. A cache past `expiresAtMs` is not shown. The Grok CLI credits row is unchanged.

**Why:** Grok Bot keeps a separate weekly meter from the CLI's `creditUsagePercent`. On 2026-10-12 the CLI snapshot was 1% and reset on 2026-10-18, while the Bot cache was 100% and reset the same evening. One Grok row cannot show both.

**Rejected:** Folding the Bot percent into the Grok credits row. Fetching the Bot meter over the network. Reading the transcript blobs next to the usage cache.

## 2026-10-13 — Grok Bot cache from a previous week is dropped

**Decision:** The Grok Bot card also drops a `weekly-usage.cache` reading whose `nextResetMs` is already in the past, even when `expiresAtMs` is still in the future. The card then shows "Usage cache predates this week" instead of the dead percent.

**Why:** The laptop hibernated through the weekly reset. The app had not rewritten its cache yet, so the last slice (100% from the week that just ended) still looked "not expired" and the card kept showing 100% after the meter had cleared to ~5%. `expiresAtMs` alone cannot detect a week boundary the app slept through; `nextResetMs` in the past is exactly that boundary.

**Rejected:** Shortening the trust window below `expiresAtMs` (fabricates a TTL the app did not set). Ignoring the cache until the app rewrites it (indistinguishable from a genuinely full week).

## 2026-10-14 — OpenCode skill list, and Fix with Grok

**Decision:** `verify.sh` lists OpenCode skills with `opencode api skill.list --standalone`. The subshell exit is captured, so `set -e` cannot abort the script. A non-zero exit is a FAIL. An empty `data` array is an INFO. A non-empty list that omits a tracked name is a FAIL. The boot dashboard calls a verify run with no `== PASS` and no `FAIL` lines `verify aborted`, with the exit code and the last output line. The 1config detail layer has a Fix with Grok button (`f` does the same). It opens `omarchy-launch-tui` on `grok --cwd ~/.agents` with the open detail lines, or every non-ok vital when no detail is open. A close-slip line whose first field is `fail` is a fault on the Boot slip tile.

**Why:** Login on 2026-10-14 printed `verify FAIL (0)` and NOT READY. OpenCode 2.0.28 removed `opencode debug skill` (the command exits 1 with help text). `verify.sh` is `set -euo pipefail`, so that exit killed the script before `bad()` and before the summary. The dashboard greps `^  FAIL  `, counts zero, and writes `verify FAIL (0)`. The replacement list command returns `"data":[]` because OpenCode scans with `{*.md,**/SKILL.md}` and Bun 1.4.2 matches nothing for that brace. Failing the boot on that empty list would stay red until upstream changes the glob. The skill files and the Claude symlinks are still checked. The button is how the next slip reaches grok without copying the lines by hand.

**Rejected:** Keeping `opencode debug skill` and ignoring its exit (the check would pass on help text). Treating an empty `skill.list` as a FAIL (every boot stays NOT READY for a Bun glob this repo cannot patch). A headless `grok -p` that edits `~/.agents` from the panel (no one is watching the tools). Patching the OpenCode binary.

**Scope:** OpenCode 2.x only. OpenCode 1.x is "2026-10-16 — OpenCode 1.x skill list falls back to debug skill".

## 2026-10-14 — First-letter hotkeys and full refresh on `r` in `firstintegral.1config`

**Decision:** Every shortcut in the `firstintegral.1config` panel footer uses the first letter of its label as its hotkey (`r` `re-read`, `f` `fix`, `s` `spend`, `v` `vitals`, `l` `limits`, `q` `quiet`, `m` `models`; `esc` `close`/`back`), with legacy `g`, `u`, and `a` kept as aliases in `handleTextKey` and all footer chips clickable. Pressing `r` (or right-clicking the bar icon) calls `Service.refreshAll()`, which immediately runs `usage.py --refresh-go` and triggers `omarchy-agent-usage-update --limits-only` followed by another fresh read when it finishes.

**Why:** Previously `r` only re-read local files without `--refresh-go` or provider limits, leaving cached limits stale unless the user separately knew to press `u`, while `limits` (`u`) and `quiet` (`a`) did not match the first letter of their labels.

**Rejected:** Making `r` block the local vitals/ledger update until `omarchy-agent-usage-update` finishes (running both gives an immediate local + Go update and a second pass once provider limits return).

## 2026-10-16 — OpenCode 1.x skill list falls back to debug skill

**Decision:** `hooks/opencode-skill-list.sh` runs `opencode api skill.list --standalone`. When that command is absent — stderr is the top-level help (`Commands:`) and does not list `opencode api` — it runs `opencode debug skill` and returns that JSON. Any other non-zero exit stays a failure. Empty `data` stays an INFO only for the 2.x command. A 1.x list that omits a tracked name is a FAIL.

**Why:** Boot on 2026-10-16 fast-forwarded the brain and verify printed NOT READY. This machine's OpenCode is 1.18.35. mise `latest` resolved to 2.0.29, and that GitHub release tag 404s, so the 2.x CLI cannot be installed. `opencode api` is not a 1.x command, so the 2026-10-14 check exited 1. `opencode debug skill` on 1.18.35 exits 0 and lists the tracked skills. The 2.x rule is unchanged: ignoring a `debug skill` exit would pass on help text.

**Rejected:** Treating every `api` exit 1 as success. Installing OpenCode 2.0.29 from a tag that has no release asset. Leaving boot NOT READY until a 2.x package exists.

## 2026-10-31 — verification-before-completion ships collect-evidence.sh

**Decision:** `skills/verification-before-completion/collect-evidence.sh` finds a project's checks, runs each one fresh, and prints a table: status, exit code, duration, command, and the last lines of each failure. Commands come from `--cmd`, else `.verify`, else detection. Exit `0` all passed, `1` a failure, `2` nothing to run, `64` usage. `--dry-run` lists and runs nothing. `SKILL.md` keeps the judgment and tells the agent to paste the table before a completion claim. `collect-evidence-test.sh` drives it against stub tools on PATH. Both are invoked with `bash`, so neither depends on the exec bit.

**Why:** The skill said "run the command" but left the agent to pick it, run it, and summarize the result by hand. The script makes the evidence the same shape every time, and it says out loud when nothing ran.

**Rejected:** Naming it `verify.sh` (the brain's own `verify.sh` sits at the repo root, and "run verify.sh" would be ambiguous). Parsing `package.json` with node (the script stays bash with no runtime dependency). A not-installed tool is not a skip: exit 127 shows as `MISSING` and fails the run. The one exception is `cargo clippy`, an optional component, which is listed only when it is installed.

## 2026-10-31 — research-loop: OpenResearch (`orx`) as a skill, not a dependency

**Decision:** `skills/research-loop/` is a tracked skill for experiments run through alphaXiv/OpenResearch (`orx`, MIT, pinned at `a92fd471`/v0.2.23). OpenResearch is not vendored, `setup.sh` does not install it, and `verify.sh` does not require it. `orx-install.sh` downloads the static `openresearch-cli-<arch>-unknown-linux-musl.tar.xz` release asset and refuses unless its sha256 equals the pin in the script. It installs the binary under `~/.local/lib/openresearch-cli/<version>/` with a `~/.local/bin/orx` wrapper. The wrapper exports `ORX_TELEMETRY_ENV=off`, `ORX_NO_UPDATE_CHECK=1`, `OPENRESEARCH_CLI_DISABLE_UPDATE=1`, and `NO_UPDATE_NOTIFIER=1`. The script persists `orx telemetry off` and ends with `check`. `orx-ledger.sh` reads `orx.db` read-only and has two gates: `prior` (has this idea already run?) and `prereg-check` (the description has `Hypothesis:`, `Prediction:`, and `Decision rule:` lines, and no run is done or in flight). Before launch, the hypothesis is committed as `prereg.md` on the node branch, so the run's commit shows it came before the result. `orx-install-test.sh` tests both scripts against a stub binary and a fixture DB. All three run with `bash`.

**Why:** OpenResearch is CLI-first and integrates with agents only through a skill file. Its experiment tree is a local SQLite DB. Each node is a git branch with a fixed run command, and nodes freeze once a run answers them. That fits pre-registered work in first-integrals-ai, darboux-ml-integrability, and the trading lab. It runs in OpenCode, Cursor, Codex, and Grok, because the skill only calls the CLI. Three defaults conflict with 1config. Telemetry is opt-out (`api.openresearch.sh`), and `orx telemetry off` sends a consent event unless `ORX_TELEMETRY_ENV` is not `production`. The documented installs are `curl | sh` or a self-updating AppImage. Releases ship sha256 files only (no GPG, cosign, or attestations). The wrapper and the pin address all three: a tarball unpacked by hand has no cargo-dist receipt, so it never self-updates. The pin was cross-checked against the `.sha256` sidecar and GitHub's server-side asset digest (`orx-install.sh pin-info`).

**Rejected:** Vendoring the repo or its `agent-skills/` (it ships several releases a week, and `orx skill` already prints the matching manual). `orx install-skills`: its Codex target is `~/.agents/skills/orx`, inside this repo. The AppImage (it self-replaces, verified only by a sha256 from the same release). The cargo-dist installer script (`curl | sh`). Installing from `setup.sh` (most machines never run experiments). An MCP server (upstream has none for agents; `orx mcp-gate` is an internal Claude permission bridge). Trusting the DB description alone as the pre-registration (`orx exp desc --set` can overwrite it). A prose `**Policy:**` line (`verify.sh` accepts only `key=value` or `key superseded-by <heading>`).

**Rule:** Bump the pin only after `pin-info` shows the sidecar and the GitHub digest agree, and after re-reading `src/telemetry.rs`. `--backend openresearch|hf|modal|tinker`, `orx login`, and `orx feedback` wait for an explicit yes.

## 2026-11-01 — GitHub web-flow public key is imported, not trusted

**Decision:** `setup.sh` imports `hooks/github-web-flow.asc`, the public keys GitHub publishes for web commits. The live fingerprint is `968479A1AFF927E37D1A566BB5690EEEBB952194` (`GitHub <noreply@github.com>`). Ownertrust stays unset, so a good web signature is `%G?` = `U`. `verify.sh` and `sync.sh` already accept `U`. `verify.sh` checks that fingerprint in the file and in the keyring.

**Why:** `9950d8b` and `280af30` were committed by `GitHub <noreply@github.com>`. This keyring had no public key, so `%G?` was `E` and the boot slip read `verify FAIL`. `sync.sh` will not commit while verify fails, so a new local signature cannot clear that row. GitHub's API already reports both commits verified. Importing the public key makes the existing signatures checkable. The file in the repo is the pin.

**Rejected:** Rewriting those commits and force-pushing `main`. Accepting `sig=E`. Setting ultimate trust on GitHub's key. Downloading the key on every `setup.sh` run.

## 2026-12-05 — Fix button opens Claude, not Grok

**Decision:** The 1config panel's fix action (`f`, the footer chip, and the detail button) opens `claude` in `~/.agents`, labelled Fix with Claude. Panel.qml runs `omarchy-launch-tui --title=claude sh -c 'cd "$1" && exec claude "$2"'` with the fault lines as the first prompt. This replaces the grok launch from "2026-10-14 — OpenCode skill list, and Fix with Grok".

**Why:** The owner asked for Claude as the default agent for 1config fixes. Claude Code has no `--cwd` flag, and `omarchy-launch-tui` opens in the shell's `$PWD`, so a `cd` wrapper sets the working directory. `--title=claude` keeps the window title the agent's name instead of `sh`.

**Rejected:** Reading Omarchy's default agent (`omarchy-default-agent`) at click time: the prompt and flags differ per harness, and the owner named Claude. Keeping grok as a fallback when claude is missing: the vitals already check that `claude` is on `PATH`.

## 2026-12-07 — Updater leaves distro-packaged Grok and OpenCode to the package manager

**Decision:** `updater/update-apps.sh` asks `pacman -Qqo`, then `dpkg-query -S`, who owns the resolved `grok` and `opencode` binaries. A binary owned by a package is skipped with a `from distro package <name> — skip` log line, like a mise-managed one, and `--needs-net` does not count it. Claude keeps its CDN path.

**Why:** On the Omarchy desktop `grok` is pacman `grok-cli` (`/usr/bin/grok`, `GROK_DISABLE_AUTOUPDATER=1`) and `opencode` is pacman `opencode`. Every boot `grok update` failed with `npm was not found on your PATH` and `opencode upgrade` with `Could not detect the installation method`, so the dashboard's tool-updates row stayed a warn. The laptop's vendor installs never hit it.

**Rejected:** Putting mise's node on the updater PATH (`grok update` would then npm-install a second copy that shadows the package). Running `sudo pacman -S` from cron (needs root, and system upgrades belong to the person). Treating the failure as a soft skip by matching its error text (brittle across versions).

## 2026-12-28 — Websites on a VPS: one playbook, text only

**Decision:** `playbooks/vps-sites.md` holds the rules for a website that a VPS serves, and one row in the table in `AGENTS.md` triggers it in any project folder. The agent finds the user's server (the project's `AGENTS.md`, the machine-notes clone, key `vps` in `local.json`, `~/.ssh/config`) and asks when that is not clear. It names the web server and uses that server's section: OpenLiteSpeed, nginx, Apache, or Caddy. The rules: answer 403 for `.env` files and for `.git` at any depth and in any letter case; compare the server's config with the project's copy and back it up before an edit; leave every other site as it is; redirect HTTP to HTTPS except under `/.well-known/`; set `X-Content-Type-Options`, `X-Frame-Options`, `Referrer-Policy`, and a Content-Security-Policy that fits the site; upload only the public directory; record the status of every site before and after; validate, reload gracefully, and restore the backup when a site breaks. Cloudflare: see the next entry. `setup.sh` installs nothing for the file. `create-project.md`, the sites rule in `AGENTS.md`, `SETUP.md`, and `README.md` link it.

**Policy:** vps_sites_install=none

**Why:** The owner asked for it on 2026-12-28 with three limits: this repo is public, so the file names no server of any person; an install changes no server; a machine with no VPS is not affected. A playbook meets all three: it is read by path in all five tools, and a machine that never deploys never opens it. The server lines were not written from memory. Each one ran in a container of that server (OpenLiteSpeed 1.9.6, nginx 1.31.11, Apache 2.4.72, Caddy 2.11.9) against 20 paths that must answer 403 and 10 that must pass, and the lines in the file are the ones that gave 0 wrong. The usual forms leaked in the same run. An nginx regex `location` let 4 of 20 through under a `^~` prefix location. An Apache `.htaccess` let 4 of 20 through when a subdirectory had rewrite rules of its own. A bare Caddy `respond` let 20 of 20 through in a site built from `handle` blocks. Also measured: `openlitespeed -t` exits 1 on a clean config; OpenLiteSpeed ignores a `Header` line in `.htaccess`; an nginx `location` with its own `add_header` loses the four from the `server` level; Caddy answered 308 on HTTP for each path tried, `/.well-known/` too.

**Rejected:** A skill: Cursor gets no tracked skills, and a description match is weaker than a row in the table. A deploy script or hook in this repo: it would have to hold or read a server address, and then an install could reach a server. A `vps` key in `local.json.example`: every key there must change what `setup.sh` writes, and this one must change nothing, so `verify.sh` tests the opposite for it. The container run as a `verify.sh` or CI step: four images, about 1 GB; `[vps-sites]` runs the two patterns over a path table instead. A page in `hooks/welcome.js`: the eight pages describe the install, and this topic is for a person with a VPS. Wider patterns (`.envrc`, `.gitignore`): the owner gave the two patterns, and a wider one can block a file a site means to serve. `Strict-Transport-Security` by default: a browser keeps it for `max-age`, so it waits for a yes.

**Rule:** A change to a server's lines in that file is run on that server before `sync.sh`. `[vps-sites]` checks the patterns and the case-insensitive mark only; it does not start a web server.

## 2026-12-28 — Cloudflare defaults are set, not recommended

**Decision:** When a site's domain is on Cloudflare, the agent sets four defaults as part of the site: the site's DNS records proxied, SSL/TLS mode Full (strict), Always Use HTTPS on, and Bot Fight Mode on. The origin has a valid certificate before the mode changes. The old value of each zone-wide setting is read and written in the user's private file first. An exception in that file wins. Every other DNS or CDN change still waits for a yes. This replaces the text of commit `c33e3e8`, which said to recommend the four and to change none without a yes.

**Policy:** vps_sites_cloudflare=set-four-defaults

**Why:** The owner said so on the same day: the four are the standard for every site, and a recommendation makes each deploy wait for the same answer. The first text followed the first request, which said recommend and ask. Read on Cloudflare's own pages on 2026-12-28, and not run against an account: `settings/ssl` value `strict` is Full (strict), and `full` does not check the certificate; an origin certificate that fails the check gives error 526; Bot Fight Mode turns JavaScript Detections on, which puts a script from `/cdn-cgi/challenge-platform/` into every HTML page, it may challenge API and app traffic, and a WAF rule cannot skip it.

**Rejected:** A yes for each setting (the owner's words: do it). Setting them with no record of the old values: three of the four cover the whole zone, and a restore needs them. Full (strict) before the certificate: visitors get 526. Defaults for another CDN: not asked for, and not read.
