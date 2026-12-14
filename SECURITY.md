# Security policy

## Reporting a vulnerability

Report it privately. On the repository's GitHub page, open the
**Security and quality** tab and click **Report a vulnerability**
([how it works](https://docs.github.com/en/code-security/how-tos/report-and-fix-vulnerabilities/privately-reporting-a-security-vulnerability)).

Do not put the details in a public issue or pull request. If there is no
**Report a vulnerability** button, open an issue that only asks for a private
contact.

Include the plugin version, your operating system and the steps to reproduce.
Remove API keys, tokens, sandbox ids and private hostnames from anything you
send.

Fixes are made to the latest release only.

## What is in scope

This plugin's recipe and repository. Examples: a secret that reaches output,
logs, state files or process arguments; a way for a cloned repository or a
sandbox to run commands on your computer or overwrite your work; a step that
deletes a sandbox it should not.

Report problems in Agent37, Orca or Claude Code to their makers. This plugin is
unofficial.

## If a secret leaks

Revoke it first. Removing it from a file or from Git history does not take back
copies that were already fetched.

- Agent37 API key: the
  [API keys page](https://www.agent37.com/dashboard/cloud/api-keys)
- Claude Code token: see
  [Sign in to Claude Code](README.md#sign-in-to-claude-code)

## Known limits

These are known. The first two are by design and described in the
[README](README.md); the third comes from how Orca combines recipes.

- Anything running in a sandbox can read the Claude Code token.
- SSH host keys are not checked. The connection goes through Agent37's tunnel.
- A repository's own `orca.yaml` can define a recipe with the id
  `agent37-claude-code`. Orca then uses it instead of this plugin's, and it runs
  on your computer. Check the `orca.yaml` of a repository you did not write
  before you create a workspace from it.
