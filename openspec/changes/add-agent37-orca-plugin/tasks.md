# Tasks

## 1. Connection spike (paid: get the user's OK first)

- [x] 1.1 Confirm `agent37 ssh setup` has been run, create one `agent37-claude-code` sandbox by hand, and verify `ssh node@<id>.agent37.app` works with the proxy command given explicitly (no SSH config block)
- [x] 1.2 Point a throwaway `orca.yaml` recipe in a scratch repository at that sandbox using the designed `target` shape; verify Orca connects, opens a workspace and a terminal running `claude`, and that connecting wakes it after `POST /sleep`, including how long the wake takes. Create the sandbox with `CLAUDE_CODE_OAUTH_TOKEN` in `env` and verify interactive `claude` in that terminal is signed in. Record host-key behavior, any missing tools and whether the `settings.json` fallback is needed in design.md. Stop and revisit the design if Orca cannot connect
- [x] 1.3 With `auto_sleep: true` and a 300-second timeout, verify the sandbox stays running while Orca is connected, sleeps after Orca disconnects, and that connecting again wakes it and succeeds. Also sleep the workspace in Orca, leave Orca open, and verify the sandbox is still asleep after several minutes. Record the results in design.md; stop and revisit if any of these fails
- [x] 1.4 Delete the spike sandbox and verify it is gone from `GET /v1/instances`

## 2. Public repository groundwork

- [x] 2.1 Set the repository's commit address to the GitHub `noreply` address and rewrite the unpushed history to it; verify no commit on any branch has another author or committer address
- [x] 2.2 Add `LICENSE` (MIT, Matt Gagliardi) and extend `.gitignore` to cover key files and local state; verify `git check-ignore` matches sample names
- [x] 2.3 Scan the full history with `gitleaks` (install it if missing) and search it for personal email addresses and real sandbox ids; verify nothing is found

## 3. Plugin and create/destroy

- [x] 3.1 Add `orca-plugin.json` (manifest version 2, `declarative`, no capabilities, id `agent37-sandbox`, license `MIT`, no `publisher`, `engines.orca >=1.4.246`) and `recipes/claude-code.json` with placeholder steps; verify `orca plugin validate .` passes
- [x] 3.2 Add `tests/recipe.test.sh` that extracts each command from the recipe, runs `sh -n`, and runs it with stub `curl`, `ssh`, `agent37` and a temporary `HOME`; verify it fails for a deliberately broken command
- [x] 3.3 Implement `create`: prerequisite checks, settings resolution, sandbox creation and state file, SSH wait, repository transfer, result JSON, cleanup trap. Verify with tests for: missing prerequisites, including no `origin` remote, make no API call; each setting source and default; request body including `auto_sleep` and the idle timeout; local Git identity set in the sandbox; Claude token taken from the environment, then the file, and omitted with a message when neither exists; token written into the sandbox settings and not sent in the request body; first-run and trust flags merged without losing existing keys; `proxyCommand` uses the full Node and `agent37` paths and works without Node on `PATH`; token absent from output, state and arguments; cleanup on a mid-way failure; result matches the SSH schema; API key absent from output, state and arguments
- [x] 3.4 Implement `destroy` without fetching yet; verify with tests for success, `404`, missing state file with stdin payload, and no id at all
- [x] 3.5 Switch to a `provisioned-root` checkout, so that Orca does not remove the workspace's files before `destroy` runs; verify with tests for the branch and start commit Orca passes, the schema 2 results, and the refusals before any API call

## 4. Suspend and resume

- [x] 4.1 Implement `suspend`; verify with tests for success, `409 try_again` retry and `502 memory_not_saved`
- [x] 4.2 Implement `resume`; verify with tests for a fresh connection result, the bounded wait timing out, and a deleted sandbox

## 5. Bringing work back

- [x] 5.1 Add the fetch step to `suspend` and `destroy`; verify with tests against two real local repositories (the stub `ssh` runs commands locally): new branch, fast-forward, diverged, checked-out, and local commits and uncommitted files unchanged
- [x] 5.2 Add the uncommitted-changes snapshot and save commits on a detached HEAD in any sandbox worktree; verify with tests that detached commits are saved, in the main checkout and a linked worktree, tracked and untracked changes are saved, ignored files are not, the sandbox index and files are unchanged, and a second run creates nothing new
- [x] 5.3 Add the failure rules; verify with tests that a failed fetch still sleeps with a warning, blocks delete, is overridden by the discard setting, and is skipped when no checkout was recorded

## 6. Documentation and CI

- [x] 6.1 Write `README.md`: prerequisites, install and enable, settings, the Cloud VM setting, creating, saving and revoking the `claude setup-token` token, custom snapshots, what is transferred each way, the need for an `origin` remote, **Open anyway** for private repositories, folder trust, the first-connect time, disk size, clearing a workspace whose sandbox was deleted outside Orca (`orca environment forget`), pushing from your computer, fetching by hand, discarding, auto-sleep behavior, costs and manual cleanup; verify every command in it runs or matches `--help`. State that the plugin is unofficial and creates paid sandboxes on the user's own account
- [x] 6.2 Add `SECURITY.md` (private vulnerability reporting) and `CONTRIBUTING.md` (tests, no secrets, no paid resources); verify their links and commands
- [x] 6.3 Add the test workflow and Dependabot configuration as design.md describes; verify with `actionlint` and check each rule in the design against the files

## 7. End-to-end (paid: get the user's OK first)

- [x] 7.1 Load the plugin with `orca plugin dev load .`, verify the recipe appears for a private test repository with no `orca.yaml`, and run `orca vm recipe doctor agent37-claude-code --provision` if it accepts plugin recipes (otherwise note that and rely on 7.2)
- [x] 7.2 Verify in Orca: create a workspace from a private repository, note what Orca's environment check reports and continue with **Open anyway**, confirm `claude` shows no first-run or trust prompt, check branches and `origin`, commit and leave an uncommitted file, sleep, wake, delete with **Remove Project from Orca**; confirm both arrived locally, push the branch from the host, and confirm in Agent37 that no sandbox remains
- [x] 7.3 Verify sleep through the plugin with a 300-second timeout: stays running while connected, sleeps after quitting Orca, wakes on reconnect, and stays asleep after sleeping the workspace with Orca open
- [x] 7.4 Save a `claude setup-token` token, start Orca from the desktop, and verify two workspaces created at once are both signed in; build an image from `claude-code-base` with one extra tool, set `git config agent37.template`, and verify a workspace from it works (SSH, sign-in, the tool); delete test sandboxes and templates

## 8. Publish (public and hard to undo: get the user's OK first)

- [x] 8.1 Repeat the scan from 2.3 on every branch to be pushed, then create the public repository and push; verify GitHub detects the MIT license
- [x] 8.2 Turn on secret scanning, push protection, private vulnerability reporting and the lockdown design.md lists (issues and pull requests off, GitHub-owned actions only, approval for outside runs, rulesets for `main` and `v*`); verify each setting, and that the workflow passes on Linux and macOS
- [ ] 8.3 Add the `orca-plugin` topic, tag `v<version>` matching the manifest and push the tag; verify the listing at `https://orca.dev/plugins/<owner>/<repo>` and that installing from it offers the recipe
