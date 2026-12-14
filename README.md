# Agent37 Sandboxes for Orca (unofficial)

An [Orca](https://orca.dev) plugin that runs each workspace in its own
[Agent37 Cloud](https://www.agent37.com/docs) sandbox, over SSH, with Claude
Code. The sandbox is created, slept, woken and deleted with the workspace.

**This plugin is unofficial.** Agent37 and Orca have not endorsed it. **It
creates paid sandboxes on your own Agent37 account.** Read
[Costs and cleanup](#costs-and-cleanup) before you use it.

**Limited maintenance:** I have little time to maintain this plugin. Issues and
pull requests are turned off, and a change in Orca, Agent37 or Claude Code may
break it without a prompt fix. You are welcome to fork it. Report security
problems [privately](SECURITY.md).

**Status:** tested end to end on macOS with Orca 1.4.308, and offline against
stand-ins for Agent37. It has not been used with Orca on Linux.

## Prerequisites

On your computer (macOS or Linux; Windows is not supported):

- Orca 1.4.246 or later
- `git` 2.29 or later, `curl` and `ssh`
- Node 20 or later
- The Agent37 CLI: `npm install -g agent37`

`node` and `agent37` must be on the `PATH` that Orca runs with.

On your Agent37 account:

- A wallet balance of at least one day of the sandbox's running rate
- An API key from the
  [dashboard](https://www.agent37.com/dashboard/cloud/api-keys)

Then run this once:

```sh
agent37 ssh setup
```

It saves your API key in `~/.config/agent37/config.json`, registers
`~/.ssh/id_ed25519` (creating it if needed) and adds a `Host *.agent37.app`
block to `~/.ssh/config`. If the key has a passphrase, load it into your SSH
agent. The plugin never prompts for it.

The repository you work on needs at least one commit and an `origin` remote,
and must not be a shallow clone.

## Install and enable

1. In Orca, turn on **Settings → Experimental → Cloud VM**.
2. Install the plugin from **Settings → Plugins**, or from a terminal:

   ```sh
   orca plugin install mattgagliardi/agent37-sandbox
   ```

   The command stops, lists what the plugin may do and prints an approval
   fingerprint. Run it again with `--approve <fingerprint>`. If plugins are
   turned off, run `orca plugin system on` first.

On macOS, if `orca` is not on your `PATH`, it is at
`/Applications/Orca.app/Contents/Resources/bin/orca`.

To use it, create a workspace and choose **Agent37 Claude Code** under
**Run on**. The workspace is the sandbox's main checkout, on a new branch at the
commit you chose under **Create From**.

Orca keeps a copy of the plugin's steps with each workspace, so updating the
plugin does not change workspaces that already exist.

### Your environment variables

Orca runs the plugin's steps on your computer with its whole environment,
including any API keys and tokens in it. **Settings → Experimental** names the
ones that look like credentials. The plugin reads only what it needs and does not
send your environment to the sandbox (your SSH settings may send locale
variables), but the programs it starts, such as `curl`, `ssh`, `git` and
`agent37`, inherit it.

Orca's `passEnv` option, which limits this, does not work for plugin recipes. To
pass along less, start Orca from the Dock or your app menu, not from a terminal.

## Sign in to Claude Code

Create a long-lived token once. This needs a Claude subscription, and the token
is valid for one year:

```sh
claude setup-token
```

Save it where Orca can read it however it was started. Run this, paste the
token, press Enter, then Ctrl-D:

```sh
mkdir -p ~/.config/agent37
(umask 077; cat >~/.config/agent37/claude-token)
```

`CLAUDE_CODE_OAUTH_TOKEN` in Orca's environment takes precedence over the file.
Without a token the workspace is still created, and Claude Code is not signed
in.

The token is written to `~/.claude/settings.json` inside each new sandbox.
**Anything running in the sandbox can read it**, including agents.

**Replace it:** run `claude setup-token` again and save the new token over the
old one. Sandboxes that already exist keep the old token.

**Revoke it:** open your Anthropic account settings, choose **Account** in the
left pane, and revoke the token under **Where you're logged in**. Deleting the
file or the sandboxes removes those copies, but does not revoke the token.

Creating a sandbox also marks Claude Code's first-run setup as done and trusts
the checkout and `~/orca/workspaces/<repo-name>`. Claude Code then uses the
repository's own settings without asking, so **only use repositories you
trust**.

### The Bypass Permissions warning

Orca starts Claude Code with `--dangerously-skip-permissions`, so in a new
sandbox Claude Code first warns that it is running in **Bypass Permissions**
mode. It can show the warning again after a wake. The plugin does not accept it
for you.

- **Yes, I accept** lets Claude Code run commands without asking, including ones
  that can read your token in the sandbox.
- **No, exit** returns you to the shell. Run `claude` there to start it without
  the flag.

Answer it before typing anything else in that terminal.

## Settings

Set these with `git config` in the repository, or with `git config --global` for
all repositories. An environment variable takes precedence, but an Orca started
from the desktop may not see your shell's variables.

| `git config`          | Environment variable   | Default               |
| --------------------- | ---------------------- | --------------------- |
| `agent37.template`    | `AGENT37_TEMPLATE`     | `agent37-claude-code` |
| `agent37.user`        | `AGENT37_USER`         | `node`                |
| `agent37.cpu`         | `AGENT37_CPU`          | Agent37 decides       |
| `agent37.memory`      | `AGENT37_MEMORY` (GB)  | Agent37 decides       |
| `agent37.disk`        | `AGENT37_DISK` (GB)    | Agent37 decides       |
| `agent37.region`      | `AGENT37_REGION`       | Agent37 decides (`us`) |
| `agent37.idleTimeout` | `AGENT37_IDLE_TIMEOUT` | `3600` seconds        |
| `agent37.discard`     | `AGENT37_DISCARD`      | off                   |

For example:

```sh
git config agent37.disk 8
git config agent37.idleTimeout 7200
```

- CPU, memory and disk come in fixed
  [shapes](https://www.agent37.com/docs/agents-api/instance-sizing).
- A region other than `us` creates a
  [VM instance](https://www.agent37.com/docs/agents-api/vm-instances), whose
  compute costs 2.5 times as much.
- The idle timeout can be from 300 seconds to three days.
- The default disk is 4 GB, about 200 MB of which Orca's own helper uses. Orca
  warns that this is small. Raise `agent37.disk` for larger projects.

A file in a cloned repository cannot change these settings.

### Custom images

To start workspaces with your tools already installed, build an Agent37
[custom image](https://www.agent37.com/docs/agents-api/custom-image) from the
Claude Code base image. Put this `Dockerfile` in an empty folder, with your own
tools in place of `jq`:

```dockerfile
FROM ghcr.io/agent37-platform/claude-code-base:latest

USER root
RUN apt-get update && apt-get install -y --no-install-recommends jq \
 && rm -rf /var/lib/apt/lists/*
USER node
```

Then build it on Agent37 and tell the plugin to use it:

```sh
agent37 templates build path/to/folder --name my-image
git config agent37.template my-image
```

Everything in the folder is uploaded, so keep secrets out of it. Do not install
anything under `/home/node`: the sandbox's own disk hides it. The base image
does not have the app integrations that `agent37-claude-code` adds. Rebuild to
get newer versions.

The default `agent37-claude-code` sandboxes
[cannot be snapshotted](https://www.agent37.com/docs/agents-api/instances/snapshot),
so set up your tools in an image instead. To delete an image you no longer use:

```sh
printf 'Authorization: Bearer %s\n' "$AGENT37_API_KEY" |
  curl -sS -X DELETE -H @- https://api.agent37.com/v1/templates/my-image
```

If a template already holds a folder with the repository's name, it is renamed
to `<repo-name>.from-template-<time>` and a fresh checkout is made. A template
needs `git`, and needs `node` for the Claude Code sign-in.

## What is copied

**To the sandbox**, when it is created:

- Your local branches, tags and last-fetched `origin` branches, with their
  history. If the workspace's branch name is one you already use for another
  commit, yours stays as it is
- The `origin` URL, without any password or token in it
- Your Git name and email
- The Claude Code token, if you saved one

Not copied: uncommitted or ignored files (such as `.env`), stashes, other
remotes, submodule or Git LFS contents, Git credentials and your Agent37 API
key.

Because no Git credential is sent, the sandbox cannot fetch or push a private
`origin`. Orca's environment check reports this; choose **Open anyway**.
**Dismiss** deletes the sandbox.

**Back to your computer**, when you suspend or delete the workspace:

| Work in the sandbox | Saved locally as |
| --- | --- |
| A new branch, or one that can fast-forward | The same branch |
| A branch that has diverged or is checked out here | `agent37/<id>/<branch>` |
| Uncommitted and untracked files | `agent37/<id>/<branch or folder>-uncommitted` |
| Commits on a detached HEAD | `agent37/<id>/<folder>-detached` |

`<id>` is the start of the workspace's environment id. A number is added to a
name rather than lose an earlier commit. Your commits and files are never
overwritten.

**Not brought back:** ignored files, stashes, tags, changes inside submodules,
the contents of a repository cloned inside the checkout, and files outside the
checkout and its worktrees. They are lost when the sandbox is deleted.

### Use and push the work

The sandbox cannot push for you. Push from your computer:

```sh
git branch --list 'agent37/*'
git push origin <branch>
```

To apply saved uncommitted changes to the branch you have checked out, without
committing them:

```sh
git cherry-pick --no-commit agent37/<id>/<branch>-uncommitted
```

### Fetch by hand

Work is not fetched when a sandbox sleeps on its own. Suspend and wake the
workspace, or fetch a branch yourself. Each file in
`~/.local/state/orca/agent37/` (under `$XDG_STATE_HOME` if you set it) records
a sandbox id and its checkout folder.

```sh
git fetch node@<id>.agent37.app:<folder> <branch>
git log FETCH_HEAD
```

This wakes a sleeping sandbox.

## Sleep, wake and delete

- **Suspend VM** fetches the work and puts the sandbox to sleep. If the fetch
  fails it still sleeps, with a warning, and the work stays on its disk.
- **Auto-sleep:** a sandbox sleeps after the idle timeout (one hour by default)
  once nothing is connected. An open Orca connection counts as activity, so
  **a connected sandbox keeps running and billing**. Orca can hold the
  connection for a few minutes after you quit.
- **Running tasks** do not count as activity. If you disconnect, a task still
  running when the timeout ends is paused.
- **Waking:** reconnecting wakes the sandbox. So does any other SSH connection
  to it. If Agent37 could not save its memory, it boots fresh: files are kept,
  running processes are not.
- **First connect** to a new sandbox includes uploading Orca's helper. It took
  under a minute in most tests and about 4.5 minutes in one. Later connections
  take seconds.

### Delete a workspace

Orca greys out **Delete Worktree** for these workspaces. Instead, right-click
the workspace and choose **Remove Project from Orca**. Despite the name, this
removes that workspace and deletes its sandbox; your local project stays in
Orca. Wake a sleeping workspace first: removing one while asleep is untested.

The work is fetched first, and the sandbox is deleted only if that succeeds. A
stopped sandbox is started to fetch it.

If the fetch fails, the sandbox is kept and keeps billing, and Orca says only
that the VM could not be destroyed. Check that the sandbox is reachable and that
you can write to your local repository, then choose **Remove Project from Orca**
again. To delete it without its work:

```sh
git config agent37.discard true
# remove the workspace in Orca, then:
git config --unset agent37.discard
```

## Costs and cleanup

Agent37 [bills per minute](https://www.agent37.com/docs/agents-api/billing).
On 14 December 2026 the default shape (2 vCPU, 4 GB) cost $4.72 a month if left
running. A sleeping or stopped sandbox bills its disk alone, at $0.08 per GB a
month, **until it is deleted**. Snapshots bill for storage in the same way.

Check now and then that no sandbox is left over. Sandboxes made by this plugin
are named `orca-<environment id>`. See the
[usage page](https://www.agent37.com/dashboard/cloud/usage), or with
`AGENT37_API_KEY` set:

```sh
printf 'Authorization: Bearer %s\n' "$AGENT37_API_KEY" |
  curl -sS -H @- https://api.agent37.com/v1/instances
```

To delete one permanently, with its files:

```sh
printf 'Authorization: Bearer %s\n' "$AGENT37_API_KEY" |
  curl -sS -X DELETE -H @- https://api.agent37.com/v1/instances/<id>
```

### A sandbox deleted outside Orca

Orca may then be unable to remove the workspace ("Could not connect to the
remote Orca runtime"). Find the environment's name and forget it:

```sh
orca environment list
orca environment forget --environment <name> --yes
```

## License

[MIT](LICENSE)
