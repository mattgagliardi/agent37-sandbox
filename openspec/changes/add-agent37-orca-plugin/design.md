# Design

## Context

See proposal.md - Why. Observed in Orca 1.4.308 (app bundle and `orca skills get orca-per-workspace-env`) and Agent37's docs:

- A plugin recipe is a JSON file of command strings. Orca runs each with the system shell, `cwd` set to the workspace repository. No variable points to the plugin folder, so a recipe cannot call a script shipped with the plugin.
- Lifecycle steps receive `ORCA_VM_INSTANCE_ID` (`orca-<uuid>`) among other `ORCA_*` variables. `create` and `resume` print one JSON result; SSH mode returns `connection.type: "ssh"` with a `target` that accepts `proxyCommand` and `identityFile`.
- A repository recipe with the same id takes precedence over a plugin's.
- Orca sends SSH keepalives every 15 seconds, and Agent37 counts an open SSH session with keepalives as activity.
- Any request to a sleeping instance's URLs, including SSH through the tunnel, wakes it. The request is held while memory is restored; a rebuild takes longer and boots fresh. A stopped instance stays down.
- Plugin recipes need Orca's **Settings → Experimental → Cloud VM** turned on (stated by several published recipe plugins).
- The SSH `target` a recipe can return has no agent-forwarding field.
- Agent37 SSH has no dialable port. It needs `agent37 tunnel <host>` as the proxy command. The `agent37` CLI (0.4.1) has no instance lifecycle commands.
- `agent37 ssh setup` registers `~/.ssh/id_ed25519.pub`, saves the API key to `~/.config/agent37/config.json`, and adds a `Host *.agent37.app` block to `~/.ssh/config`.

The reference implementation is `stablyai/orca-plugins/plugins/multipass-recipes`.

## Goals / Non-Goals

**Goals:**
- A plugin that is a manifest plus one recipe file, with `agent37` the only dependency beyond standard tools.
- No leaked paid sandboxes in ordinary failure cases.

**Non-Goals:**
- See proposal.md - Impact (out of scope).
- Keeping a disconnected sandbox awake while its agent is busy.
- Sharing code between lifecycle steps. Each command string stands alone.

## Decisions

### The sandbox's checkout is the workspace (`provisioned-root`)
The recipe sets `checkoutMode: "provisioned-root"`: `create` makes the branch Orca names (`ORCA_REPO_BRANCH`) at the commit Orca chose (`ORCA_REPO_REF_HEAD`) in the sandbox's primary checkout, and `create` and `resume` print result schema 2. `create` refuses before any API call if Orca asked for another schema, or if that commit is not one a branch, tag or `HEAD` leads to, since the bundle could not carry it. Orca 1.4.246 has this mode (added 2026-08-13).

Alternative rejected: Orca's default, a linked worktree added by Orca (decided with the user on 2026-12-14). On delete, Orca 1.4.308 removes that worktree in the sandbox before it runs `destroy`, so uncommitted files were lost in the end-to-end test. No recipe step runs earlier.

The costs, observed on Orca 1.4.308: **Delete Worktree** is greyed out, and the workspace is deleted with **Remove Project from Orca**, which runs `destroy` and leaves the local project in place. Orca stores a copy of the recipe with each workspace, so a fix in a new release does not reach existing ones.

### Inline POSIX `sh` in the recipe JSON
Each step is a self-contained script, as in the Multipass plugin. Alternatives: a Node CLI run by `npx` (rejected by the user: avoid extras); scripts copied into each user's repository (loses the "no repo change" property). The cost is JSON-escaped scripts and some duplication between `create` and `resume`.

The JSON file is the only source. There is no generator.

### `curl` and `sed`, no `jq`
Only a few scalar fields are read from API responses (`id`, `status`, error message), so `sed`/`grep` patterns are enough. The API key is passed to `curl` through `-H @-` or a config on stdin so it never appears in `ps`.

Key lookup order: `AGENT37_API_KEY`, then `~/.config/agent37/config.json`. The file matters because a desktop-launched Orca may not have the shell's environment.

### SSH through `agent37 tunnel`
The result is `target: { label, host: "<id>.agent37.app", port: 22, username, identityFile: "~/.ssh/id_ed25519" (expanded), identitiesOnly: true, proxyCommand }`. `proxyCommand` runs Node with the `agent37` script, both by absolute path (from `command -v node` and `command -v agent37`), and names the literal host, so it depends on neither `PATH`, `%h` expansion nor the SSH config block. `agent37` alone starts with `#!/usr/bin/env node` and fails where Node is not on `PATH`, as with an nvm install. The spike used the resolved `.js` path without spaces; a path with spaces, and a version-manager shim in place of the script, are untested. Requiring a global install is preferred to `npx -y agent37`, which adds a resolve on every connection. Alternative: Orca-server mode, rejected (needs an Orca build in the image and an unauthenticated public port).

Orca installs its own helper on the sandbox over SSH; it listens only locally and no public port is opened. The recipe neither installs nor starts it. Spike observation (2026-12-13, Orca 1.4.308): the first connect uploaded `orcad` and a Node runtime to `~/.orca-remote` (186 MB of the 4 GB disk), and its processes listened on `127.0.0.1` only. A new sandbox has none of it, so expect the upload on each new workspace.

### Settings from environment, then `git config`
`AGENT37_TEMPLATE` / `git config agent37.template`, and likewise `user`, `cpu`, `memory`, `disk`, `region`, `idleTimeout` (env `AGENT37_IDLE_TIMEOUT`). `git config` gives per-repo and global scope with no new file format, and its values are not carried by a clone. Alternatives: a committed config file (lets a cloned repo choose what you pay for); one recipe per template (only covers fixed choices). Defaults: template `agent37-claude-code`, user `node`, idle timeout 3600; other fields are omitted from the request so Agent37 or the template decides. `resources` is sent only with the keys that are set; `type: "vm"` is added when the region is not `us`. The disk stays at Agent37's default (4 GB for this template) although Orca warns it is small; the `disk` setting raises it.

`node` is the user the agent template runs as, and `/home/node` is the persistent disk, so a Claude Code login is picked up.

### Tools come from a custom image
To start with tools installed, the README has the user build an image `FROM ghcr.io/agent37-platform/claude-code-base` with `agent37 templates build` and set `agent37.template`; the recipe needs no change and the plugin builds nothing. That base has Claude Code outside `/home/node` and a `node` account that accepts SSH keys ([Dockerfile](https://github.com/agent37-platform/templates/blob/main/images/b2b/claude-code/Dockerfile), read 2026-12-14). Decided with the user on 2026-12-14, after Agent37 refused to snapshot an `agent37-claude-code` sandbox. Alternatives rejected: forking a prepared sandbox, which needs a different create call with no documented `Idempotency-Key`, keeps a source sandbox alive and copies whatever is on its disk; snapshotting, which only works from other templates.

### Claude Code sign-in by setup token
The user runs `claude setup-token` once. `create` reads `CLAUDE_CODE_OAUTH_TOKEN`, else `~/.config/agent37/claude-token`. Over SSH, with the token on standard input, it merges it into the `env` block of the sandbox user's `~/.claude/settings.json` (mode 600). It is not sent in the create body: an SSH session does not see instance `env` (spike, 2026-12-13), and leaving it out keeps it off the instance record. The host file exists for the same reason as the API key file. It is not a `git config` setting, which would leave it in listings and repository config. Alternative rejected: snapshotting a signed-in sandbox, because copies of one login share a rotating refresh token and the Sprites plugin warns that they sign each other out.

With a token, `create` also skips Claude Code's first-run prompts by merging `hasCompletedOnboarding: true` into `~/.claude.json`, and `hasTrustDialogAccepted: true` for the checkout, which is the workspace, and for `$HOME/orca/workspaces/<repo-name>`, where Orca puts any worktree the user adds later. The checkout showed no prompt in the end-to-end test; the parent folder is not yet verified. Both merges run with the sandbox's `node`; a template without it gets a message and no sign-in. Trusting the folder means Claude Code does not ask before using the repository's own settings.

### Identity and idempotency
`create` sends `Idempotency-Key: $ORCA_VM_INSTANCE_ID`, `name: $ORCA_VM_INSTANCE_ID`, `auto_sleep: true`, `idle_timeout_seconds`, and writes the returned id to `${XDG_STATE_HOME:-$HOME/.local/state}/orca/agent37/$ORCA_VM_INSTANCE_ID`. A lost response is retried with the same key and body, which returns the same instance. Later steps read the state file, then `userData.instanceId` from the stdin payload. The result's `userData` carries `provider`, `instanceId`, `user` and `projectRoot`. The state file records the SSH user too, and later steps use it rather than the current setting, which may have changed. The state file gains `projectRoot` only once the checkout exists, which tells `destroy` whether there is anything to fetch.

A `trap` deletes the sandbox on any failure or signal before the result is printed. `destroy` treats `404` as success and removes the state file, but Orca may not reach `destroy` when the sandbox was deleted outside it (see Spike observations). Without an id it exits non-zero naming `$ORCA_VM_INSTANCE_ID`.

### Repository transfer by `git bundle` over SSH
Bundle all local refs to a temp file and stream it through `ssh ... 'cat > repo.bundle'` (the exec API body is capped at 1 MB). Clone to `$HOME/<repo-name>` for the SSH user, fetch `refs/remotes/origin/*` from the bundle, check out the branch and commit Orca asked for, then set `origin` to the local URL with credentials removed: all userinfo from `http` and `https` URLs, and only a password from other schemes, so that `ssh://git@host/…` keeps its user. `projectRoot` is taken from the remote `$HOME`, not assumed. Uncommitted changes are not transferred.

A custom template can already hold a folder at `$HOME/<repo-name>`, such as an earlier checkout. `create` renames it to `<repo-name>.from-template-<timestamp>` and makes a fresh checkout, deleting nothing.

The repository must have an `origin` remote: Orca matches the local and sandbox copies by remote identity and cannot register one without it. `create` checks this with the other prerequisites, before any API call.

No Git credential is sent, so Orca's environment check fails for an `origin` the sandbox cannot read, such as a private repository. The user chooses **Open anyway**; **Dismiss** runs `destroy`. This is documented, not worked around. Alternative: cloning in the sandbox, which needs a Git token there.

### Sleep and wake
`suspend` fetches sandbox work, then calls `POST /sleep`; `502 memory_not_saved` counts as success and `409 try_again` is retried. `resume` calls `POST /start`, polls until `running`, waits for SSH, and prints the connection again.

`suspend` tries `POST /sleep` up to 10 times, 5 seconds apart, also after a lost response or another `5xx`, since sleeping a sleeping instance returns the same ack. A `200` whose `status_reason` is `memory_not_saved` gets the same warning as the `502`. It fails at once on `404` or any other refusal, such as the `400` for a sandbox that is not `running` (Agent37's sleep docs, checked 2026-12-14). It never removes the state file.

`resume` tries `POST /start` up to 24 times, 5 seconds apart, after a lost response, a `5xx` or `409 try_again`. Other refusals, such as `409 instance_limit_reached` or `402`, fail at once with Agent37's message. A `202` is polled like any start. It takes the SSH user and `projectRoot` from the state file or the stdin payload (Agent37's start docs, checked 2026-12-14).

### Auto-sleep relies on Agent37's own idle timer; connecting wakes
Sandboxes are created with `auto_sleep: true`. Because an open Orca connection counts as activity, the timer runs only after Orca disconnects (app closed, computer asleep or offline), and reconnecting wakes the sandbox through the tunnel with no recipe step. The proxy command never refuses a connection: waking on connect is the wanted behavior. Refusing while a workspace is slept, as the Prized plugin does, was considered and not adopted. The default is 3600 seconds rather than Agent37's 900, to give an unattended task time to finish. Alternatives: keep auto-sleep off (idle sandboxes bill until slept by hand); keep busy agents awake with an in-sandbox heartbeat (needs a public port or the API key inside the sandbox); have the sandbox sleep itself while connected (same key problem, and Orca's reconnect would wake it).

### Work comes back by fetch; the user pushes
`suspend` and `destroy` run `git fetch` on the host from `<user>@<id>.agent37.app:<projectRoot>`, with `GIT_SSH_COMMAND` carrying the same proxy command, key and `BatchMode`. No Git credential reaches the sandbox. Alternatives rejected by the user: signing in to Git inside a snapshot; copying the host credential into the sandbox. SSH agent forwarding is not available in a recipe result.

- Refs are fetched into a temporary `refs/agent37-incoming/<id>/` namespace, applied, and removed. Each is applied with `git fetch . <ref>:refs/heads/<branch>` without `+`, which only creates or fast-forwards, after checking that no worktree has the branch checked out (Git before 2.35 does not check linked worktrees). A branch that already has the commit is left alone. Saved branches are `agent37/<id>/<branch>`, where `<id>` is the first 8 characters of the environment's uuid (`ORCA_VM_INSTANCE_ID` without `orca-`), or of the sandbox id without one; a name that would lose a commit gets a numeric suffix, up to 100.
- Uncommitted work: for each sandbox worktree, `git add -A` into a temporary index, `write-tree`, and `commit-tree` on `HEAD`, leaving the real index and files alone. The commit date is taken from `HEAD`, so unchanged content produces the same commit and no new branch. The index copy keeps its modification time. The sandbox records these commits under `refs/agent37-out/`, and they are saved as `agent37/<id>/<branch or worktree folder>-uncommitted` unless a local branch already has them. If this fails, the branches are still fetched. A repository nested inside a worktree is recorded only as a commit id, and changes inside submodules are not saved.
- Detached HEAD: a commit there is on no branch, so the branch fetch misses it. For each sandbox worktree with a detached HEAD whose commit no local branch contains, it is saved as `agent37/<id>/<worktree folder>-detached`, with the same suffix rule.
- `create` copies the local `user.name` and `user.email` into the sandbox repository.
- `destroy` deletes only after a successful fetch. Exceptions: the sandbox is already gone, no checkout was recorded, or `AGENT37_DISCARD` / `git config agent37.discard true` is set. A stopped sandbox is started first. "Already gone" means `GET` returns `404` or a deleted status. `AGENT37_DISCARD` or `agent37.discard` counts when it is `true`, `yes`, `on` or `1`. Before fetching, `destroy` waits for SSH. A failed snapshot blocks the delete like a failed fetch, after the branches have been fetched. When `destroy` fails, Orca keeps the workspace and says only that the VM could not be destroyed; choosing **Remove Project from Orca** again retries. Orca 1.4.308 showed no retry under **Settings → Experimental**.
- To fetch at other times, the user sleeps and wakes the workspace or runs `git fetch` by hand (documented).

All polls are bounded. A plugin recipe cannot set `timeoutSeconds`: the same strict schema rejects it.

### Public repository, MIT licensed
The repository is public and licensed MIT: short, permissive and detected by GitHub. Apache-2.0 adds a patent grant at the cost of more obligations, which a recipe of shell scripts does not need. Commits use the author's GitHub `noreply` address; the earlier history was rewritten to it on 2026-12-13, before anything was pushed.

### Listed in Orca's community directory
Checked on 2026-12-13 against [orca.dev/plugins/add](https://orca.dev/plugins/add), Orca's [listing policy](https://github.com/stablyai/orca/blob/main/docs/reference/plugin-listing-policy.md) and [authoring guide](https://github.com/stablyai/orca/blob/main/docs/reference/plugin-authoring.md). There is no submission: the directory indexes public, non-fork repositories that have the `orca-plugin` topic, `orca-plugin.json` (manifest version 2) at the root, a license and a `vX.Y.Z` tag. Listings are checked by machine, not reviewed.

- Plugin id `agent37-sandbox`; Orca prefixes the repository owner. `publisher` is left out, as the authoring guide says for `engines.orca >=1.4.246` (the orca.dev page still says to set it).
- The description and README say the plugin is unofficial, since the policy forbids implying that a company endorses it. Connecting to a paid service with the user's own account is allowed.
- Everything committed is installed, within 2,000 files and 50 MiB. No executables, archives, symlinks, `node_modules/` or `.orca/`.
- A release sets `version` in the manifest and tags that commit. A published tag is never moved.

### Secrets are kept out by scanning
`gitleaks` scans the full history before the first push and in CI, using `.gitleaks.toml`, which adds rules for Agent37 keys (`sk_live_`) and Claude Code setup tokens to its defaults. GitHub secret scanning and push protection are turned on. Tests use obviously fake keys and ids. `.gitignore` is a backstop, not the control.

### CI uses only what is free
GitHub charges Actions usage to the repository owner, not to whoever triggered the run ([billing](https://docs.github.com/en/billing/concepts/product-billing/github-actions)), so billing the triggering user is not possible. Standard GitHub-hosted runners are free for public repositories, so no one is charged if the workflows use nothing else:

- One test workflow on `ubuntu-latest` and `macos-latest`, on pushes to `main` and on `pull_request`, never `pull_request_target`.
- No larger or self-hosted runners, artifacts, caches or repository secrets. A self-hosted runner is also unsafe on a public repository.
- `permissions: contents: read`, third-party actions pinned to commit SHAs, `timeout-minutes` on every job, and superseded runs cancelled.
- `gitleaks` is a pinned release checked against its checksum.
- Outside contributors' runs need approval, and only GitHub's own actions, pinned by commit, are allowed.

### Locked down for limited maintenance
Decided on 2026-12-14: the owner has little time to maintain the plugin, and the README says so.

- Issues, pull requests, the wiki, projects and discussions are turned off. Private vulnerability reporting is the only inbox, because the plugin runs scripts on users' computers.
- Rulesets block force pushes and deletion on `main`, and updates and deletion of `v*` tags, with no bypass.
- There is no Dependabot version updating: its updates arrive as pull requests. Action pins and `gitleaks` are updated by hand, and a stale pin affects only this repository's checks.
- The repository is not archived, because the directory leaves archived repositories out.
- Verified on 2026-12-14: rulesets work on a public repository of a free personal account, and **Report a vulnerability** is still offered with issues off.
- `v0.1.0` was published the same day and listed within an hour. `orca plugin install mattgagliardi/agent37-sandbox` installed it, offering the `agent37-claude-code` recipe.

## Spike observations (2026-12-13, Orca 1.4.308)

- With `proxyCommand` calling Node and `agent37.js` by absolute path, Orca connected, opened a linked worktree under `~/orca/workspaces/` in the sandbox, and ran `claude` signed in from the `settings.json` token.
- Claude Code still showed first-run setup prompts (theme and others) before its prompt. The plan does not handle this yet.
- A repository with no `origin` failed with "Failed to register the recipe-created project root". Adding the same `origin` to both copies fixed it. Orca's code matches the two copies by remote identity. The plan does not handle this yet.
- Orca's environment check contacts `origin` from the sandbox. With an unreachable URL it failed and offered "Open anyway" or "Dismiss" (which runs `destroy`). Private repositories are expected to hit this, since no Git credential reaches the sandbox; not yet tested with one.
- The check warned that 3.8 GB free is low on the default 4 GB disk.
- The first connect took about 4.5 minutes, mostly uploading Orca's helper. A later one on the same sandbox reached the environment check within 27 seconds.
- Sleep tests with a 300-second idle timeout all passed: the sandbox stayed running for 8 minutes while Orca was connected and idle; it was asleep about 6 minutes after Orca was quit (Orca keeps an SSH master for up to 300 seconds, `ControlPersist=300`); and after **Suspend VM** it stayed asleep for 7 minutes with Orca open.
- Reopening Orca after auto-sleep woke the sandbox and reconnected in under 10 seconds, and the Claude Code session still answered.
- Quitting Orca leaves its local `Orca Agents` terminal host running; it held no connection to the sandbox.
- Orca renamed the workspace and its branch (`catshark` to `greeting-hello`) after the first Claude message.
- After **Suspend VM**, resuming from Orca ran the `resume` step and reconnected in about 5 seconds.
- Host keys: Orca runs `/usr/bin/ssh` without host-key options, so the `Host *.agent37.app` block from `agent37 ssh setup` applies (`StrictHostKeyChecking no`, no known-hosts file). No prompt appeared and nothing was added to `known_hosts`.
- No missing tool blocked Orca. The image has no `sftp-server`.
- After the first-run prompts, `~/.claude.json` held `hasCompletedOnboarding: true` and `hasTrustDialogAccepted: true` per project folder. Writing these at create time is expected to skip the prompts; not tested.
- Orca adds its own hooks to `~/.claude/settings.json`, so any write there must merge.
- With the sandbox already deleted outside Orca, deleting its workspace in Orca failed with "Could not connect to the remote Orca runtime" and the `destroy` step did not run. `orca environment forget --environment <name> --yes` removed the dead connection.

## End-to-end observations (2026-12-14, Orca 1.4.308)

- With the plugin loaded by `orca plugin dev load`, **Agent37 Claude Code** appeared under **Run on → Per-Workspace Environment** for a private repository with no `orca.yaml`. `orca vm recipe doctor` reads only `orca.yaml` and rejects a plugin recipe (`orca_yaml.exists`).
- The first `create` took about 40 seconds. Orca's environment check failed on the private `origin` and warned about 3.8 GB free, as expected; **Open anyway** worked.
- Claude Code showed no first-run or folder trust prompt. Orca started it with `--dangerously-skip-permissions`, which showed Claude Code's Bypass Permissions warning. The plan does not handle this yet.
- With a linked worktree, **Suspend VM** and wake worked, and delete brought commits back but lost an uncommitted file: Orca had removed the worktree before `destroy` ran.
- With a temporary `provisioned-root` copy of the recipe: delete brought back commits and uncommitted files; suspend and wake worked once `resume` also printed schema 2; two workspaces created at once were separate, and removing one left the other; with the local repository made read-only, `destroy` kept the sandbox, and removing again afterwards fetched and deleted.
- Orca warns that recipe scripts get its full environment and suggests `passEnv`. A plugin recipe cannot use it: Orca 1.4.308 rejects the whole plugin with `unrecognized_keys` (checked with `orca plugin validate` on a copy), and the [plugin recipe schema](https://github.com/stablyai/orca/blob/main/src/shared/plugins/artifacts/plugin-vm-recipe-artifact.ts) on `main` is the same (checked 2026-12-14). `passEnv` exists only for `orca.yaml` recipes. The recipe reads named variables only and forwards none to the sandbox itself. The README says so.
- A repository's `orca.yaml` recipes are listed beside plugin recipes; one with the same id replaces the plugin's (read in Orca 1.4.308's code, not tried). A repository could therefore stand in for `agent37-claude-code`.
- Task 7.2 passed with the `provisioned-root` recipe: the environment check failed on the private `origin` and warned about disk space, **Open anyway** worked, Claude Code showed no first-run or trust prompt and answered, the branch, `origin` and commit identity were right, the sandbox stayed asleep for 3.5 minutes after **Suspend VM** and woke on opening, and **Remove Project from Orca** on the running workspace brought back the commits and the uncommitted files (ignored ones excluded) and left no sandbox.
- After a wake, Orca restarted Claude Code with `--dangerously-skip-permissions`, so the Bypass Permissions warning showed again. Decided with the user: leave the warning for them to answer and describe it in the README, since accepting it for them would turn off a safety prompt.
- Decided with the user: removing a sleeping workspace stays untested for now.
- Task 7.3 passed with a 300-second idle timeout: the sandbox stayed running for 8 minutes while Orca was connected and idle, was asleep about 5.5 minutes after Orca was quit, woke within 5 seconds of starting Orca again, and stayed asleep for 8 minutes after **Suspend VM** with Orca open.
- Task 7.4, first part: with Orca started without a shell's environment, two workspaces created at once were both signed in from the saved token file.
- Task 7.4, snapshot: not possible as written. Agent37 refused to snapshot a workspace sandbox with `400 invalid_request`: instances of `agent37-claude-code` cannot be saved as templates ([snapshot docs](https://www.agent37.com/docs/agents-api/instances/snapshot), checked 2026-12-14). Its docs allow `agent37-base`, `agent37-ubuntu` and your own templates; `agent37-base` has no Claude Code. The plan and README now use a custom image instead.
- Task 7.4 passed with an image built `FROM claude-code-base` plus one tool: `create` reached the sandbox over SSH as `node`, the tool was present, Claude Code was signed in and showed no first-run or trust prompt, and delete brought back a commit and an uncommitted file. The environment check appeared after about 110 seconds, against about 35 with `agent37-claude-code`, seen once. The test image and sandbox were deleted.

## Risks / Trade-offs

- [Orca's SSH client may not behave like system `ssh` with `proxyCommand`, or may reject or prompt on an unknown or changed host key (Agent37 regenerates keys on relocation)] → Spike this against a real sandbox before writing the scripts (task 1). If it fails, stop and revisit the connection decision.
- [Orca's SSH relay may need tools the lean Claude Code image lacks, or may not survive sleep] → Covered by the same spike.
- [While Orca stays connected, an idle sandbox never sleeps and bills at the full rate] → Documented; sleeping the workspace in Orca stops compute billing.
- [A task still running when the timeout expires is paused, and in-flight network requests may fail on wake] → Configurable timeout up to 3 days; documented.
- [If Agent37 cannot save memory, the sandbox boots fresh and running processes are lost] → Files are kept; documented.
- [Orca may reconnect on its own after the user sleeps a workspace, waking the sandbox and restarting billing; the Upstash Box plugin reports this] → The spike checks it. If it happens, stop and decide with the user, since the fix would mean refusing some connections.
- [A wake can outlast Orca's SSH connect timeout, or meet `409 try_again` while a sleep is still being written] → Verify in the spike.
- [The Claude Code token is readable inside the sandbox, including by an agent Orca starts with `--dangerously-skip-permissions`] → Accepted by the user; documented, including how to revoke and replace it. Existing sandboxes keep the old token.
- [Each new sandbox repeats Orca's helper upload, about 4.5 minutes in the spike] → Documented. Whether a fork or a snapshot can avoid it is left for later.
- [Auto-sleep does not run the recipe, so work is not fetched then] → It stays on the sandbox disk; the next suspend or destroy fetches it.
- [Ignored files are not fetched and are lost on delete] → Documented.
- [A failed delete shows only that the VM could not be destroyed, not the recipe's reason or how to discard] → Documented in the README.
- [Removing a sleeping workspace has not been tested] → The README says to wake it first.
- [If every create response is lost, a sandbox can exist with no recorded id] → Idempotent retry; `destroy` names it for manual removal.
- [A passphrase-protected `id_ed25519` needs an SSH agent] → Documented; scripts use `BatchMode=yes` so they fail fast instead of hanging.
- [A secret reaches the public history] → Revoke it first; rewriting history does not take back a copy already fetched.
- [GitHub changes what is free for public repositories] → Workflows stay minimal; review billing if GitHub announces a change.
- [Inline scripts are hard to review] → A test script extracts each command and runs `sh -n` and stubbed behavior tests. Test-only, nothing extra ships.
