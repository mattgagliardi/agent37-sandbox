# Proposal

## Why

Orca can run each workspace in its own disposable environment, but it has no way to use an Agent37 Cloud sandbox for that. A plugin makes "Run on: Agent37" a picker choice, with the sandbox created, slept, woken and deleted along with the workspace.

## What Changes

- Add an Orca plugin (this repository's root) that contributes one environment recipe, `agent37-claude-code`, with `create`, `suspend`, `resume` and `destroy` steps.
- The recipe connects over SSH through Agent37's tunnel. Orca installs its own helper on the sandbox over SSH; it listens only locally and no public port is opened.
- The sandbox template defaults to `agent37-claude-code` and can be overridden per repository or per machine without editing the plugin, including with a custom snapshot.
- New sandboxes receive a copy of the local repository, so private repositories need no Git credentials in the sandbox.
- The sandbox's primary checkout is the workspace (Orca's `provisioned-root` mode), so that deleting a workspace cannot remove uncommitted files before they are fetched.
- Sleeping or deleting a workspace first fetches the sandbox's commits, and a snapshot of its uncommitted changes, into the local repository. The user pushes from their own computer. Existing local work is never overwritten.
- Sandboxes are created with Agent37 auto-sleep on (1 hour by default), so a sandbox Orca is no longer connected to stops billing for compute. Connecting from Orca wakes a sleeping sandbox.
- Claude Code is signed in with a long-lived token the user creates once with `claude setup-token`, written into each new sandbox's Claude Code settings, with first-run setup marked done.
- The lifecycle steps are inline shell scripts in the recipe file, following Orca's published Multipass recipe plugin. The plugin ships no helper program or npm package.
- Add a README covering setup, configuration, signing in to Claude Code, and cost and cleanup.
- Publish the repository publicly on GitHub under the MIT license, and meet Orca's requirements for automatic listing in its community plugin directory.
- Keep secrets and personal data out of the files and Git history, and add the usual public-repository files and settings.
- Run tests in GitHub Actions using only what is free for public repositories.

## Capabilities

### New Capabilities

- `agent37-workspace-environment`: Provisioning, connecting to, suspending, resuming and destroying an Agent37 sandbox as an Orca per-workspace environment, including user configuration and failure behavior.
- `public-plugin-repository`: Publishing the plugin safely as a public repository, including secrets, automation cost, license and directory listing.

### Modified Capabilities

None. The project has no existing specs.

## Impact

- New files: `orca-plugin.json`, `recipes/`, `tests/`, `README.md`, `LICENSE`, `SECURITY.md`, `CONTRIBUTING.md`, `.github/`. The repository has no code today.
- User prerequisites: Orca 1.4.246 or later on macOS or Linux with **Settings → Experimental → Cloud VM** turned on; the official `agent37` CLI (needs Node 20+) with `agent37 ssh setup` run once; `curl`, `git`, `ssh`; a repository with an `origin` remote; a funded Agent37 workspace; for a signed-in Claude Code, a token from `claude setup-token`.
- External API: Agent37 Sandbox API (`https://api.agent37.com/v1/instances`). Running the recipe costs money.
- Out of scope: Windows hosts, Orca-server connection mode, Git credentials inside the sandbox (pushing from it), building custom images, and inclusion in the official catalog that Stably maintains (`stablyai/orca-plugins`).
