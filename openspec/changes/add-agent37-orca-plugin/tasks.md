# Tasks

## 1. Connection spike (paid: get the user's OK first)

- [x] 1.1 Confirm `agent37 ssh setup` has been run, create one `agent37-claude-code` sandbox by hand, and verify `ssh node@<id>.agent37.app` works with the proxy command given explicitly (no SSH config block)
- [x] 1.2 Point a throwaway `orca.yaml` recipe in a scratch repository at that sandbox using the designed `target` shape; verify Orca connects, opens a workspace and a terminal running `claude`, and that connecting wakes it after `POST /sleep`, including how long the wake takes. Create the sandbox with `CLAUDE_CODE_OAUTH_TOKEN` in `env` and verify interactive `claude` in that terminal is signed in. Record host-key behavior, any missing tools and whether the `settings.json` fallback is needed in design.md. Stop and revisit the design if Orca cannot connect
- [x] 1.3 With `auto_sleep: true` and a 300-second timeout, verify the sandbox stays running while Orca is connected, sleeps after Orca disconnects, and that connecting again wakes it and succeeds. Also sleep the workspace in Orca, leave Orca open, and verify the sandbox is still asleep after several minutes. Record the results in design.md; stop and revisit if any of these fails
- [x] 1.4 Delete the spike sandbox and verify it is gone from `GET /v1/instances`

## 2. Plugin and create/destroy

- [ ] 2.1 Add `orca-plugin.json` (manifest version 2, `declarative`, no capabilities, no `publisher`, `engines.orca >=1.4.246`) and `recipes/claude-code.json` with placeholder steps; verify `orca plugin validate .` passes
- [ ] 2.2 Add `tests/recipe.test.sh` that extracts each command from the recipe, runs `sh -n`, and runs it with stub `curl`, `ssh`, `agent37` and a temporary `HOME`; verify it fails for a deliberately broken command
- [ ] 2.3 Implement `create`: prerequisite checks, settings resolution, sandbox creation and state file, SSH wait, repository transfer, result JSON, cleanup trap. Verify with tests for: missing prerequisites, including no `origin` remote, make no API call; each setting source and default; request body including `auto_sleep` and the idle timeout; local Git identity set in the sandbox; Claude token taken from the environment, then the file, and omitted with a message when neither exists; token written into the sandbox settings and not sent in the request body; first-run and trust flags merged without losing existing keys; `proxyCommand` uses the full Node and `agent37` paths and works without Node on `PATH`; token absent from output, state and arguments; cleanup on a mid-way failure; result matches the SSH schema; API key absent from output, state and arguments
- [ ] 2.4 Implement `destroy` without fetching yet; verify with tests for success, `404`, missing state file with stdin payload, and no id at all

## 3. Suspend and resume

- [ ] 3.1 Implement `suspend`; verify with tests for success, `409 try_again` retry and `502 memory_not_saved`
- [ ] 3.2 Implement `resume`; verify with tests for a fresh connection result, the bounded wait timing out, and a deleted sandbox

## 4. Bringing work back

- [ ] 4.1 Add the fetch step to `suspend` and `destroy`; verify with tests against two real local repositories (the stub `ssh` runs commands locally): new branch, fast-forward, diverged, checked-out, and local commits and uncommitted files unchanged
- [ ] 4.2 Add the uncommitted-changes snapshot; verify with tests that tracked and untracked changes are saved, ignored files are not, the sandbox index and files are unchanged, and a second run creates nothing new
- [ ] 4.3 Add the failure rules; verify with tests that a failed fetch still sleeps with a warning, blocks delete, is overridden by the discard setting, and is skipped when no checkout was recorded

## 5. Documentation

- [ ] 5.1 Write `README.md`: prerequisites, install and enable, settings, the Cloud VM setting, creating, saving and revoking the `claude setup-token` token, custom snapshots, what is transferred each way, the need for an `origin` remote, **Open anyway** for private repositories, folder trust, the first-connect time, disk size, clearing a workspace whose sandbox was deleted outside Orca (`orca environment forget`), pushing from your computer, fetching by hand, discarding, auto-sleep behavior, costs and manual cleanup; verify every command in it runs or matches `--help`

## 6. End-to-end (paid: get the user's OK first)

- [ ] 6.1 Load the plugin with `orca plugin dev load .`, verify the recipe appears for a private test repository with no `orca.yaml`, and run `orca vm recipe doctor agent37-claude-code --provision` if it accepts plugin recipes (otherwise note that and rely on 6.2)
- [ ] 6.2 Verify in Orca: create a workspace from a private repository, note what Orca's environment check reports and continue with **Open anyway**, confirm `claude` shows no first-run or trust prompt, check branches and `origin`, commit and leave an uncommitted file, sleep, wake, delete; confirm both arrived locally, push the branch from the host, and confirm in Agent37 that no sandbox remains
- [ ] 6.3 Verify sleep through the plugin with a 300-second timeout: stays running while connected, sleeps after quitting Orca, wakes on reconnect, and stays asleep after sleeping the workspace with Orca open
- [ ] 6.4 Save a `claude setup-token` token, start Orca from the desktop, and verify two workspaces created at once are both signed in; snapshot one, set `git config agent37.template`, and verify a workspace from the snapshot works; delete test sandboxes and snapshots
