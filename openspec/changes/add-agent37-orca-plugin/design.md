# Design

## Context

See proposal.md - Why. Observed in Orca 1.4.308 (app bundle and `orca skills get orca-per-workspace-env`) and Agent37's docs:

- A plugin recipe is a JSON file of command strings. Orca runs each with the system shell, `cwd` set to the workspace repository. No variable points to the plugin folder, so a recipe cannot call a script shipped with the plugin.
- Lifecycle steps receive `ORCA_VM_INSTANCE_ID` (`orca-<uuid>`) among other `ORCA_*` variables. `create` and `resume` print one JSON result; SSH mode returns `connection.type: "ssh"` with a `target` that accepts `proxyCommand` and `identityFile`.
- A repository recipe with the same id takes precedence over a plugin's.
- Orca sends SSH keepalives every 15 seconds, and Agent37 counts an open SSH session with keepalives as activity.
- Any request to a sleeping instance's URLs, including SSH through the tunnel, wakes it. The request is held while memory is restored; a rebuild takes longer and boots fresh. A stopped instance stays down.
- Plugin recipes need Orca's **Settings → Experimental → Cloud VM** turned on (stated by several published recipe plugins; already on for this user).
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

### Inline POSIX `sh` in the recipe JSON
Each step is a self-contained script, as in the Multipass plugin. Alternatives: a Node CLI run by `npx` (rejected by the user: avoid extras); scripts copied into each user's repository (loses the "no repo change" property). The cost is JSON-escaped scripts and some duplication between `create` and `resume`.

The JSON file is the only source. There is no generator.

### `curl` and `sed`, no `jq`
Only a few scalar fields are read from API responses (`id`, `status`, error message), so `sed`/`grep` patterns are enough. The API key is passed to `curl` through `-H @-` or a config on stdin so it never appears in `ps`.

Key lookup order: `AGENT37_API_KEY`, then `~/.config/agent37/config.json`. The file matters because a desktop-launched Orca may not have the shell's environment.

### SSH through `agent37 tunnel`
The result is `target: { label, host: "<id>.agent37.app", port: 22, username, identityFile: "~/.ssh/id_ed25519" (expanded), identitiesOnly: true, proxyCommand }`. `proxyCommand` uses the absolute path from `command -v agent37` and the literal host, so it does not depend on `%h` expansion or on the SSH config block. Requiring a global install is preferred to `npx -y agent37`, which adds a resolve on every connection. Alternative: Orca-server mode, rejected (needs an Orca build in the image and an unauthenticated public port).

### Settings from environment, then `git config`
`AGENT37_TEMPLATE` / `git config agent37.template`, and likewise `user`, `cpu`, `memory`, `disk`, `region`, `idleTimeout` (env `AGENT37_IDLE_TIMEOUT`). `git config` gives per-repo and global scope with no new file format, and its values are not carried by a clone. Alternatives: a committed config file (lets a cloned repo choose what you pay for); one recipe per template (only covers fixed choices). Defaults: template `agent37-claude-code`, user `node`, idle timeout 3600; other fields are omitted from the request so Agent37 or the snapshot decides. `resources` is sent only with the keys that are set; `type: "vm"` is added when the region is not `us`.

`node` is the user the agent template runs as, and `/home/node` is the persistent disk, so a Claude Code login is picked up.

### Claude Code sign-in by setup token
The user runs `claude setup-token` once. `create` reads `CLAUDE_CODE_OAUTH_TOKEN`, else `~/.config/agent37/claude-token`, and sends it in the create body's `env`, with the body on `curl`'s stdin so the token is not in `ps`. The file exists for the same reason as the API key file. It is not a `git config` setting, which would leave it in listings and repository config. Alternative rejected: snapshotting a signed-in sandbox, because copies of one login share a rotating refresh token and the Sprites plugin warns that they sign each other out.

Agent37 documents this variable for the Claude Code template but not whether an SSH session sees instance `env`. The spike checks that interactive `claude` started by Orca is signed in. If it is not, `create` writes the token over SSH into the `env` block of the sandbox user's `~/.claude/settings.json` instead.

### Identity and idempotency
`create` sends `Idempotency-Key: $ORCA_VM_INSTANCE_ID`, `name: $ORCA_VM_INSTANCE_ID`, `auto_sleep: true`, `idle_timeout_seconds`, and writes the returned id to `${XDG_STATE_HOME:-$HOME/.local/state}/orca/agent37/$ORCA_VM_INSTANCE_ID`. A lost response is retried with the same key and body, which returns the same instance. Later steps read the state file, then `userData.instanceId` from the stdin payload. The result's `userData` carries `provider`, `instanceId` and `projectRoot`. The state file gains `projectRoot` only once the checkout exists, which tells `destroy` whether there is anything to fetch.

A `trap` deletes the sandbox on any failure or signal before the result is printed. `destroy` treats `404` as success and removes the state file. Without an id it exits non-zero naming `$ORCA_VM_INSTANCE_ID`.

### Repository transfer by `git bundle` over SSH
Bundle all local refs to a temp file and stream it through `ssh ... 'cat > repo.bundle'` (the exec API body is capped at 1 MB). Clone to `$HOME/<repo-name>` for the SSH user, fetch `refs/remotes/origin/*` from the bundle, check out the current branch, then set `origin` to the local URL with userinfo stripped. `projectRoot` is taken from the remote `$HOME`, not assumed. Uncommitted changes are not transferred. Alternative: cloning in the sandbox, which needs a Git token there.

### Sleep and wake
`suspend` fetches sandbox work, then calls `POST /sleep`; `502 memory_not_saved` counts as success and `409 try_again` is retried. `resume` calls `POST /start`, polls until `running`, waits for SSH, and prints the connection again.

### Auto-sleep relies on Agent37's own idle timer; connecting wakes
Sandboxes are created with `auto_sleep: true`. Because an open Orca connection counts as activity, the timer runs only after Orca disconnects (app closed, computer asleep or offline), and reconnecting wakes the sandbox through the tunnel with no recipe step. The proxy command never refuses a connection: waking on connect is the wanted behavior. Refusing while a workspace is slept, as the Prized plugin does, was considered and not adopted. The default is 3600 seconds rather than Agent37's 900, to give an unattended task time to finish. Alternatives: keep auto-sleep off (idle sandboxes bill until slept by hand); keep busy agents awake with an in-sandbox heartbeat (needs a public port or the API key inside the sandbox); have the sandbox sleep itself while connected (same key problem, and Orca's reconnect would wake it).

### Work comes back by fetch; the user pushes
`suspend` and `destroy` run `git fetch` on the host from `node@<id>.agent37.app:<projectRoot>`, with `GIT_SSH_COMMAND` carrying the same proxy command, key and `BatchMode`. No Git credential reaches the sandbox. Alternatives rejected by the user: signing in to Git inside a snapshot; copying the host credential into the sandbox. SSH agent forwarding is not available in a recipe result.

- Refs are fetched into a temporary `refs/agent37-incoming/` namespace, applied with `git update-ref` under the rules in the spec, and removed. Saved branches are `agent37/<first 8 characters of the environment id>/<branch>`; a name that would lose a commit gets a numeric suffix.
- Uncommitted work: for each sandbox worktree, `git add -A` into a temporary index, `write-tree`, and `commit-tree` on `HEAD`, leaving the real index and files alone. The commit date is taken from `HEAD`, so unchanged content produces the same commit and no new branch.
- `create` copies the local `user.name` and `user.email` into the sandbox repository.
- `destroy` deletes only after a successful fetch. Exceptions: the sandbox is already gone, no checkout was recorded, or `AGENT37_DISCARD` / `git config agent37.discard true` is set. A stopped sandbox is started first.
- To fetch at other times, the user sleeps and wakes the workspace or runs `git fetch` by hand (documented).

All polls are bounded. The recipe also sets `timeoutSeconds` if plugin recipes honor it.

## Risks / Trade-offs

- [Orca's SSH client may not behave like system `ssh` with `proxyCommand`, or may reject or prompt on an unknown or changed host key (Agent37 regenerates keys on relocation)] → Spike this against a real sandbox before writing the scripts (task 1). If it fails, stop and revisit the connection decision.
- [Orca's SSH relay may need tools the lean Claude Code image lacks, or may not survive sleep] → Covered by the same spike.
- [While Orca stays connected, an idle sandbox never sleeps and bills at the full rate] → Documented; sleeping the workspace in Orca stops compute billing.
- [A task still running when the timeout expires is paused, and in-flight network requests may fail on wake] → Configurable timeout up to 3 days; documented.
- [If Agent37 cannot save memory, the sandbox boots fresh and running processes are lost] → Files are kept; documented.
- [Orca may reconnect on its own after the user sleeps a workspace, waking the sandbox and restarting billing; the Upstash Box plugin reports this] → The spike checks it. If it happens, stop and decide with the user, since the fix would mean refusing some connections.
- [A wake can outlast Orca's SSH connect timeout, or meet `409 try_again` while a sleep is still being written] → Verify in the spike.
- [The Claude Code token is readable inside the sandbox and stored with the instance] → Accepted by the user; documented, including how to revoke and replace it. Existing sandboxes keep the old token.
- [Auto-sleep does not run the recipe, so work is not fetched then] → It stays on the sandbox disk; the next suspend or destroy fetches it.
- [Ignored files are not fetched and are lost on delete] → Documented.
- [If every create response is lost, a sandbox can exist with no recorded id] → Idempotent retry; `destroy` names it for manual removal.
- [A passphrase-protected `id_ed25519` needs an SSH agent] → Documented; scripts use `BatchMode=yes` so they fail fast instead of hanging.
- [Inline scripts are hard to review] → A test script extracts each command and runs `sh -n` and stubbed behavior tests. Test-only, nothing extra ships.

## Open Questions

- Which license to publish under. Affects only `LICENSE` and the manifest field.
