# agent37-workspace-environment Specification

## Purpose

Lets an Orca workspace run in its own Agent37 Cloud sandbox whose lifetime follows the workspace, from creation through sleep and wake to deletion.

## Requirements

### Requirement: Recipe is offered by the plugin
The plugin SHALL contribute an Agent37 environment recipe that Orca offers for a workspace without any change to the repository being worked on.

#### Scenario: Recipe appears after enabling
- **WHEN** the user installs and enables the plugin and opens a local repository that has no Agent37 recipe of its own
- **THEN** the Agent37 recipe is listed as a place to run a new workspace

#### Scenario: Manifest is accepted
- **WHEN** the plugin folder is checked with Orca's plugin validation
- **THEN** it passes and requests no runtime capabilities

### Requirement: Prerequisites are checked before spending money
Creation SHALL verify the required local tools, API key, SSH key and the repository's `origin` remote before creating any Agent37 resource.

#### Scenario: Missing prerequisite
- **WHEN** the `agent37` CLI, an API key or the SSH key is missing
- **THEN** creation fails with a message naming what is missing and how to fix it, and no sandbox is created

#### Scenario: Start commit cannot be copied
- **WHEN** the commit Orca asks to start from is not one that a local branch, tag or `HEAD` leads to
- **THEN** creation fails with a message saying what to do, and no sandbox is created

#### Scenario: Orca without provisioned checkouts
- **WHEN** Orca does not ask for the provisioned-checkout result format
- **THEN** creation fails with a message saying to update Orca, and no sandbox is created

#### Scenario: Repository without origin
- **WHEN** the local repository has no `origin` remote
- **THEN** creation fails with a message saying to add one, and no sandbox is created

### Requirement: Creation produces a connectable workspace host
Creating an environment SHALL create one sandbox, place the repository in it, and return SSH connection details that Orca can use.

#### Scenario: Successful creation
- **WHEN** the user creates a workspace with the Agent37 recipe
- **THEN** a sandbox is created, Orca connects to it over SSH as the sandbox's agent user, and the workspace opens on a checkout of the repository

#### Scenario: Workspace branch
- **WHEN** the sandbox checkout is created
- **THEN** the workspace is the sandbox's primary checkout, on the branch Orca names at the commit Orca chose, and local branches are unchanged

#### Scenario: Commit identity
- **WHEN** a commit is made in the sandbox
- **THEN** it uses the Git name and email configured for the local repository

#### Scenario: Private repository
- **WHEN** the repository's remote requires authentication
- **THEN** the checkout in the sandbox still succeeds without any Git credential being sent to the sandbox

#### Scenario: Local branches and remote
- **WHEN** the sandbox checkout is created
- **THEN** the local branches and last-fetched `origin` branches are available in it, and its `origin` URL matches the local one with any embedded credentials removed

#### Scenario: Failure part way through
- **WHEN** creation fails or is interrupted after the sandbox has been created
- **THEN** the sandbox is deleted and the failure reason is reported

#### Scenario: Repeated create for the same environment
- **WHEN** the create request is retried for the same Orca environment
- **THEN** no second sandbox is created

### Requirement: Sandbox settings are user-configurable
The user SHALL be able to override the template, SSH user, CPU, memory, disk, region and idle timeout without editing the plugin, per repository or for the whole machine.

#### Scenario: Default template
- **WHEN** no override is configured
- **THEN** the sandbox is created from `agent37-claude-code`

#### Scenario: Per-repository override
- **WHEN** a repository is configured to use another template, such as a custom image
- **THEN** workspaces for that repository use it and other repositories are unaffected

#### Scenario: Untrusted repository content
- **WHEN** a cloned repository contains files that attempt to set these options
- **THEN** they have no effect

#### Scenario: Invalid setting
- **WHEN** Agent37 rejects a configured value
- **THEN** creation fails and shows Agent37's error message

### Requirement: Suspend releases compute and keeps work
Suspending an environment SHALL put its sandbox to sleep so that files are kept and compute is no longer billed.

#### Scenario: Fetch fails on suspend
- **WHEN** sandbox work cannot be fetched while suspending
- **THEN** the sandbox still sleeps and a warning says the work was not fetched

#### Scenario: Suspend
- **WHEN** the user sleeps the workspace
- **THEN** the sandbox reaches the sleeping state and its files are retained

#### Scenario: Stays asleep
- **WHEN** the user has slept a workspace and has not reopened or connected to it
- **THEN** its sandbox remains asleep

#### Scenario: Sleep without saved memory
- **WHEN** Agent37 reports the sandbox asleep but could not save its memory
- **THEN** suspend succeeds

### Requirement: Idle sandboxes sleep automatically
The recipe SHALL create sandboxes with automatic sleep turned on, using an idle timeout of one hour unless the user configures another.

#### Scenario: Orca disconnected
- **WHEN** Orca stays disconnected from a sandbox for longer than the idle timeout and nothing else is using it
- **THEN** the sandbox goes to sleep and its files are kept

#### Scenario: Orca connected
- **WHEN** Orca remains connected to a sandbox for longer than the idle timeout
- **THEN** the sandbox remains running

### Requirement: Connecting wakes a sleeping sandbox
A connection from Orca to a sleeping sandbox SHALL wake it, however it went to sleep, and reach the same checkout without the workspace being recreated.

#### Scenario: Connect after automatic sleep
- **WHEN** Orca connects to a workspace whose sandbox slept on its own
- **THEN** the sandbox wakes and the connection succeeds without any other action by the user

### Requirement: Claude Code is signed in with a user-provided token
When the user has provided a long-lived Claude Code token, the recipe SHALL give it to the new sandbox so that Claude Code started from Orca is signed in.

#### Scenario: Token provided
- **WHEN** a workspace is created and a token is available
- **THEN** Claude Code started in an Orca terminal is signed in and shows no first-run setup or folder trust prompt

#### Scenario: Desktop-launched Orca
- **WHEN** Orca does not inherit the token from a shell and the token is saved in the user's Agent37 configuration folder
- **THEN** the saved token is used

#### Scenario: No token
- **WHEN** no token is available
- **THEN** the workspace is still created and a message says Claude Code is not signed in and how to provide a token

### Requirement: Sandbox work is brought back to the local repository
Before suspending or destroying an environment, the recipe SHALL fetch the sandbox's branches, and any commits on a detached HEAD in its worktrees, into the local repository, without sending Git credentials to the sandbox.

#### Scenario: New or fast-forward branch
- **WHEN** a sandbox branch does not exist locally, or the local branch of that name can fast-forward to it and is not checked out
- **THEN** the local branch of that name is created or fast-forwarded

#### Scenario: Branch that cannot be updated safely
- **WHEN** the local branch of the same name has diverged or is checked out
- **THEN** it is left unchanged and the sandbox commits are saved under an `agent37/<sandbox>/` branch

#### Scenario: Commits on a detached HEAD
- **WHEN** a sandbox worktree has a detached HEAD on a commit that no local branch contains
- **THEN** the commit is saved under an `agent37/<sandbox>/...-detached` branch

#### Scenario: Uncommitted changes
- **WHEN** a sandbox worktree has uncommitted or untracked files that are not ignored
- **THEN** they are saved to a separate local `agent37/<sandbox>/...-uncommitted` branch and the sandbox's working files are not altered

#### Scenario: Repeated fetch
- **WHEN** the sandbox is fetched again
- **THEN** unchanged work creates no new branches and no previously saved commit is discarded

### Requirement: Local work is never overwritten
Fetching sandbox work SHALL NOT rewrite or delete any existing local commit or branch, or change any local working file.

#### Scenario: Local changes present
- **WHEN** the local repository has its own commits and uncommitted changes during a fetch
- **THEN** all of them are unchanged afterwards

### Requirement: Resume restores the connection
Resuming SHALL wake the sandbox, wait until SSH is reachable, and return current connection details.

#### Scenario: Resume
- **WHEN** the user wakes a sleeping workspace
- **THEN** the same sandbox starts and Orca reconnects to the same checkout

#### Scenario: Sandbox no longer exists
- **WHEN** the sandbox was deleted outside Orca
- **THEN** resume fails with a message saying so and creates no replacement

### Requirement: Destroy removes the sandbox
Destroying an environment SHALL permanently delete its sandbox, including when creation never returned a result.

#### Scenario: Delete workspace
- **WHEN** the user deletes the workspace's environment and its work has been fetched
- **THEN** its sandbox is deleted

#### Scenario: Uncommitted work at delete
- **WHEN** the user deletes a running workspace that has uncommitted files, without suspending it first
- **THEN** the files are saved locally before the sandbox is deleted

#### Scenario: Retry after a failed delete
- **WHEN** a delete failed because work could not be fetched, the cause is fixed, and the user deletes again
- **THEN** the work is fetched and the sandbox is deleted

#### Scenario: Work cannot be saved
- **WHEN** sandbox work cannot be fetched and the user has not chosen to discard it
- **THEN** destroy fails, the sandbox is kept, and the message explains how to retry or discard

#### Scenario: Discard requested
- **WHEN** the user has chosen to discard sandbox work
- **THEN** the sandbox is deleted without fetching

#### Scenario: Checkout never completed
- **WHEN** destroy cleans up a sandbox whose repository checkout was never created
- **THEN** it is deleted without fetching

#### Scenario: Already deleted
- **WHEN** destroy runs and the sandbox no longer exists
- **THEN** destroy succeeds

#### Scenario: Sandbox cannot be identified
- **WHEN** destroy cannot determine which sandbox belongs to the environment
- **THEN** it fails and names the sandbox to look for in the Agent37 dashboard, without deleting any other sandbox

### Requirement: Secrets are not exposed
The plugin SHALL NOT place the Agent37 API key or the Claude Code token in recipe results, local state files, logs or command-line arguments, and SHALL NOT place the API key in the sandbox.

#### Scenario: Inspecting output and processes
- **WHEN** any lifecycle step runs, successfully or not
- **THEN** its output, state files and process arguments contain neither the API key nor the Claude Code token
