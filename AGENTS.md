# Agent guide

Instructions for coding agents working in this repository. This file is the
shared source for Claude Code, GitHub Copilot, Google Antigravity, OpenCode and
Codex. Edit it here; do not copy it into tool-specific files.

## Project

An Orca plugin that runs each Orca workspace in its own Agent37 Cloud sandbox,
reached over SSH. The repository root is the plugin.

Implementation has started: the lifecycle steps in `recipes/claude-code.json` are
placeholders until their tasks are done. Run `sh tests/recipe.test.sh` to test
them offline. Trust the repository over this file for what exists now.

## The plan

Work is planned with [OpenSpec](https://github.com/Fission-AI/OpenSpec). The
current change is `openspec/changes/add-agent37-orca-plugin/`:

| File          | Holds                                    |
| ------------- | ---------------------------------------- |
| `proposal.md` | Why, scope, and what is out of scope     |
| `design.md`   | Decisions, rejected alternatives, risks  |
| `specs/`      | Required behavior                        |
| `tasks.md`    | Ordered work and how to verify each step |

- Read all four before changing anything.
- `openspec instructions apply --change add-agent37-orca-plugin` prints the file
  list and progress. This works whether or not your tool has OpenSpec skills.
- Do tasks in order unless the user says otherwise. Tick a task only after its
  verification has passed.
- If reality contradicts the design, stop and tell the user. Update the OpenSpec
  files once they agree, then continue.
- After editing them, run `openspec validate add-agent37-orca-plugin --strict`.

## Money and safety

Agent37 sandboxes and snapshots are paid resources.

- Get the user's approval before any step that creates, starts or wakes one.
  Connecting over SSH to a sleeping sandbox wakes it.
- Delete only sandboxes and snapshots created for your own task. List what you
  created, and confirm it is gone when you finish.
- Tests must not reach Agent37 or spend money. Use stub `curl`, `ssh` and
  `agent37`, and a temporary `HOME`.

## Secrets

The Agent37 API key and the Claude Code token must never appear in the
repository, command-line arguments, logs, recipe output or state files. Pass
them on standard input. The API key never goes into a sandbox.

## Public repository

This repository will be public and listed in Orca's community plugin directory.
Treat every commit as published.

- Never commit secrets, personal email addresses, real sandbox ids or private
  hostnames. Tests use obviously fake values.
- Commit with a GitHub `noreply` address.
- GitHub workflows use only what is free for public repositories: standard
  hosted runners, with no larger or self-hosted runners, artifacts, caches or
  repository secrets. Never use `pull_request_target`. Keep permissions
  read-only and pin third-party actions to commit SHAs.
- Creating the repository, pushing, tagging and changing GitHub settings need
  the user's approval. Never move a published tag.
- The plugin is MIT licensed and unofficial: do not imply that Agent37 or Orca
  endorses it.

## Implementation rules

`design.md` gives the reasons. Do not change these without the user's agreement.

- Lifecycle steps are inline POSIX `sh` in the recipe JSON, which is the only
  source. No generator, helper program or npm package.
- Each step's command stands alone. It cannot call a file in this repository,
  and duplication between steps is accepted.
- No `jq`. Read the few API fields needed with `sed` or `grep`.
- Supported hosts are macOS and Linux, so avoid GNU-only and BSD-only options.
- Never overwrite or delete the user's local commits, branches or files.
- Every wait and poll has an upper bound.

## Outside behavior

Orca and Agent37 change. Check claims about them against current official docs or
the installed tools before relying on them, and record what you learn in
`design.md`. `orca skills get orca-per-workspace-env` describes Orca's recipe
format.

The `orca` CLI ships inside the macOS app and may not be on `PATH`. If so, run
`/Applications/Orca.app/Contents/Resources/bin/orca`. It is a development tool
here: the recipe itself must not depend on it.

## Conventions

- Text files use UTF-8, LF line endings and two-space indents (`.editorconfig`).
- Commit or push only when the user asks.
