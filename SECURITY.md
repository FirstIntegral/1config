# Security

1config installs rules, permission settings, and scripts for five AI coding tools, and it updates itself from GitHub at login. Two things are worth an attacker's time: the repository, because what it holds runs on every machine that follows it, and the agents, because by default they run shell commands without asking.

This file says which guards exist, what they do not cover, and how to report a hole. The decisions behind each choice are in [`docs/DECISIONS.md`](docs/DECISIONS.md).

## Report a vulnerability

Do not put the details in a public issue. Use **Security → Report a vulnerability** on the GitHub repository when GitHub offers that button. When it does not, open an issue that says only that you have a security report, and wait for a private channel.

Say what you ran, on which commit, and what happened. A proof against a scratch `HOME` is enough. Do not test against a machine or an account that is not yours.

This is one person's configuration repository. There is no bounty and no promised response time. The supported version is `main`.

## What runs, and when

| When | What runs |
|---|---|
| `bash ~/.agents/setup.sh` | Writes the four rules symlinks, one entry in Antigravity's rules manifest, the permission lists and modes in four tool configs, two Claude hooks, the guard and updater schedule, a login autostart entry, and `git config --global gpg.program`. `setup.sh --dry-run` prints the whole list. |
| Every graphical login | The boot dashboard: `hooks/brain-sync.sh` fetches and fast-forwards this checkout, `setup.sh` runs when that pull moved it, then `verify.sh`. |
| Daily, and two minutes after login | The guards: symlink check, memory-residue check. No model is called. |
| Login and resume | The updater, for the CLIs that mise does not manage. |
| Inside an agent session | The rules in `AGENTS.md`, and the scripts those rules name: `sync.sh`, `hooks/checkpoint.sh`, `hooks/notes-sync.sh`. |

All of it runs as the user. `setup.sh` never calls `sudo`. The one root-owned file is the optional resume shim, installed by hand with `sudo install`; it starts the updater as the logged-in user and does not run a user-owned script as root.

## Threat model

### Guards

| Threat | Guard | Limit |
|---|---|---|
| A push credential alone (a stolen `gh` token, a hijacked browser session) puts a commit on `main`, and every machine runs it at the next login. | `hooks/verify-incoming.sh`. The login pull and `sync.sh` take a fast-forward only when each first-parent commit is signed by a fingerprint in `BRAIN_SIGNERS` or by this machine's own signing key. The fetch URL must be on `BRAIN_REMOTE`. A commit made on github.com carries GitHub's web-flow signature: it is a warn and is not installed. An unsigned or unlisted commit is a fail. The pull fetches no tags and works on commit ids, so a tag named `main` cannot stand in for the branch. A diverged checkout is gated as well. `hooks/notes-sync.sh` runs the same gate on what it fetches from the notes repository, because an agent reads `session_compact.md` first and acts on it. | Whoever holds a listed signing key ships code to every machine. A side branch is vouched for by the signed merge that brought it in. The gate imports `BRAIN_SIGNERS.asc` from the commit it checks, and only when every key in that file is already listed: the import adds a signer's new subkey and gives no key any trust. The first clone of the notes repository is taken as it is; the gate covers what arrives after it. |
| Text that an agent read steers it into adding a signer or an origin. The agent signs with the owner's key, so the signature gate passes the commit, and every machine then trusts the new key or pulls from the new place. | `hooks/person-gate.sh`, called by `sync.sh` before anything is installed or committed. A run that would publish a change to `BRAIN_REMOTE`, `BRAIN_SIGNERS`, or `BRAIN_SIGNERS.asc` (an edit, a commit not yet pushed, a new file, a deleted file) shows the diff and goes on only when the words `change trust` are typed at a terminal. The answer is read from `/dev/tty`: a pipe cannot give it, and a run with no terminal stops with nothing committed. The push goes out only with the bytes that were confirmed. The same hold sits on the way in. The login pull (`hooks/brain-sync.sh`) does not take a signed commit that changes one of the three files, nor anything after it, asks nobody, and says so on the dashboard (exit 7). `1config pull`, run by a person, shows the diff and asks. `sync.sh` holds it too when it takes what origin has. Every other signed commit is taken at login as before. | Going out, it holds the scripted path only: plain `git push`, an edit to `sync.sh` or to the gate before the run, or a faked terminal goes around it; each is a deliberate act, not a slip. What went out that way is still held where it arrives. Coming in, a machine that already took a commit which removes the hold from `hooks/brain-sync.sh` no longer has it: the scripts themselves are not held (limit 3 below). An edit that is not published still acts at once on the machine where it was made. The scripts, `AGENTS.md`, and `permissions.json` are not held: an agent has to be able to change them. |
| A pull request that changes a script is merged after a skim. | CI (`.github/workflows/ci.yml`) runs `verify.sh --repo`, ShellCheck, and the fixtures on every pull request, with a read-only token and no secret. A merge made on github.com is web-flow signed, so no machine installs it until someone pulls it by hand. | CI shows that the fixtures pass. It does not judge intent. |
| A credential is committed to this public repository, or to a project by a checkpoint. | `hooks/secret-scan.sh` runs before every brain commit and every checkpoint. Token shapes and private-key blocks stop the commit, and `gitleaks` joins in when it is installed. A checkpoint also refuses an untracked file whose name says secret (`.env`, `*.pem`, a keystore), an untracked file over 50 MB, and the session files. A scan that did not run stops the checkpoint. | The patterns know a fixed list of shapes. Only added lines are scanned. History is not, and a secret that is already tracked is not flagged again. |
| A checkpoint pushes private notes to a repository that is not the owner's. | The push goes to the branch upstream, otherwise `origin`, and the push names that remote, so `remote.pushDefault` and `branch.<name>.pushRemote` cannot move it. The host and owner of every push URL of that remote must be on a `BRAIN_REMOTE` line. The check reads the URL as it is written in git config, with an ssh alias resolved. A URL that is not ours as written gets a second look after `insteadOf`. Otherwise the commit stays local and the script exits 14. On a foreign checkout the private files go into the repository's `info/exclude`, also from a linked worktree, and a block that cannot be written stops the checkpoint. Under `~/Projects/sites/*` a tracked or unignored `AGENTS.md` or `CLAUDE.md` stops it. | A URL the parser cannot read is not vetoed. A URL that is ours as written is not looked at again after `insteadOf`: whoever can write this machine's git config can send it elsewhere. |
| A file that replaced a rules link carries text aimed at the agents. | `hooks/check-links.sh` copies it to `backups/strays/`, restores the link, and raises a flag. No script and no model merges it into `AGENTS.md`. The dashboard names the file at every login until a person has read it and deleted it. | A person, or an agent the person asks, still does the merge. An agent that is told to merge a stray reads its text. |
| A downloaded installer is swapped. | `hooks/install-elan.sh` and `skills/research-loop/orx-install.sh` pin a version and its sha256 and run nothing on a mismatch. Each adopted skill records the upstream commit it came from. | The tool updater takes what each vendor's update channel serves. A checksum it compares comes from that same channel. |
| A tool config is edited so that a rule disappears. | `setup.sh` rewrites the permission lists from `permissions.json`, `verify.sh` fails on drift, and the symlink guard re-links the rules file. | The drift is found at the next setup, verify, login, or guard run, not at the moment it happens. |

### Not defended, on purpose

1. **Agents run shell commands without a prompt.** `bash_without_prompt` ships `true`: Claude Code `bypassPermissions`, Grok `always-approve`, OpenCode `"*": "allow"`, Antigravity CLI `always-proceed`. Text an agent reads can steer it: a web page, a dependency's README, an issue, a file in a cloned repository. The command it then runs has the user's rights, which include the files, the ssh keys, the tokens, and the signing key. The deny list is short (`rm -rf /`, `rm -rf ~`, `rm -rf $HOME`, `sudo rm *`, `mkfs*`, `dd if=* of=/dev/*`). It stops a slip, not an adversary. The red lines in `AGENTS.md` are instructions to a model, not enforcement. To opt out, set `"bash_without_prompt": false` in `local.json`, or run the tools inside a sandbox, a container, or a VM. Vigil, a separate repository, puts a human approval in front of some commands on the machines that run it; 1config neither installs it nor depends on it.
2. **A signature means "made on one of the owner's machines". It does not mean "a person approved this".** The owner's signing key has no passphrase, so that an agent can sign with nobody at the keyboard. Any process that runs as the user can sign, an agent included, and anyone who copies `~/.gnupg` holds a working key. The signature gate therefore stops an attacker who holds only a push credential. It does not stop one who runs code on a machine that signs. Disk encryption protects the key at rest. One change is held for a person all the same: `sync.sh` does not publish a change to `BRAIN_REMOTE` or `BRAIN_SIGNERS` until someone answers at a terminal (Guards, above).
3. **Each machine trusts every machine that holds a listed key.** One compromised machine can push a signed commit, and the others install it at their next login.
4. **GitHub settings are not managed from here.** Branch protection, required signatures, secret scanning, and push protection are repository settings. No guard above assumes that any of them is on.
5. **Machine notes are private, not encrypted.** `hooks/notes-sync.sh` copies untracked notes to the private repository named in `NOTES_REMOTE`: `session_compact.md`, a local `AGENTS.md`, `docs/DECISIONS.md`, and the paths in `notes.allow`. It refuses secret-looking names, at any depth and through a symlink. It does not scan content. Whoever can read that repository can read the notes.
6. **The fix button is a prompt.** The lines in the boot slip become the prompt of a `claude` session when the owner presses Fix with Claude in the panel. The dashboard's own checks write those lines. A line can carry a file name, or the last line a sync script printed.
7. **The deny rules match exact text.** `rm -rf /` is denied. `rm -fr /`, `rm -rf //`, and the same delete inside `bash -c` are not. A list of spellings is never complete, so none is kept: the list would read as a wall and it is not one. The deny list stops a slip of the hand.
8. **Autonomy off is fewer prompts, not a sandbox.** With `bash_without_prompt` false, the allowlist still runs these without a prompt: `bash`, `source`, `env`, `command`, `python`, `python3`, `node`, `uv`, `pytest`, `find`, `sed`, `awk`, and `crontab`. Each of them can start any other command or write any file the user can. The allowlist is there so that day-to-day work stays quiet when the switch is off. A person who needs a wall runs the tools in a container or a VM.
7. **A model's judgement.** The rules about red lines, force-push, and drafts before replies are followed by a language model. They fail the way a model fails.

### Out of scope

- An attacker who already runs code as the user or as root. That attacker can read the keyring, edit the tool configs, and sign.
- Physical access to an unlocked session.
- The AI vendors' services, CLIs, and update servers.
- A fork, and the changes its owner made.

## Look before you install

- `bash ~/.agents/setup.sh --dry-run` prints the diff of every tool config it would write and lists the other steps. It changes nothing.
- `bash ~/.agents/uninstall.sh` prints what it would remove. `--yes` removes it. `--restore-configs` puts back the oldest tool configs that `setup.sh` saved, and removes a tool config that did not exist before the install.
- `local.json` turns Bash autonomy off for one machine. See `local.json.example`.
- A fork replaces `BRAIN_REMOTE`, `BRAIN_SIGNERS`, `NOTES_REMOTE`, and `fork-parents.txt`. `bash ~/.agents/bin/1config fork-init` does that from your origin URL and your signing key, and leaves your key as the only signer. Take out of `BRAIN_SIGNERS` every fingerprint you do not control: a listed key can ship code to your machines. With an empty list, a login pull takes only commits signed by that machine's own key.
