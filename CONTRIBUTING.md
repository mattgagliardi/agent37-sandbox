# Contributing

This plugin has limited maintenance, so issues and pull requests are turned off.
You are welcome to fork it; this file is for that. Report security problems as
described in [SECURITY.md](SECURITY.md).

## Layout

- `orca-plugin.json` is the plugin manifest.
- `recipes/claude-code.json` holds the four lifecycle steps. It is the only
  source: no generator, helper program or npm package.
- `tests/recipe.test.sh` tests them.
- `openspec/specs/` holds the required behavior.
- `openspec/changes/archive/2026-12-14-add-agent37-orca-plugin/` holds the first release's plan: `proposal.md`, `design.md`, `specs/`
  and `tasks.md`.

## Tests

```sh
sh tests/recipe.test.sh
```

It needs `git` and `node`, and takes about a minute. If `dash` is installed, it
also checks the syntax of each step with it. `curl`, `ssh` and `agent37` are
replaced by stubs and `HOME` is temporary, so nothing reaches Agent37.

A change to a step needs a test that fails without it.

To read a step as a script:

```sh
node -e 'process.stdout.write(require("./recipes/claude-code.json").destroy)'
```

With [Orca](https://orca.dev) and
[OpenSpec](https://github.com/Fission-AI/OpenSpec) installed, also run:

```sh
orca plugin validate .
openspec validate --all --strict
```

## Rules for the recipe

[design.md](openspec/changes/archive/2026-12-14-add-agent37-orca-plugin/design.md) gives the
reasons.

- Each step is inline POSIX `sh` that stands alone. It cannot call a file in
  this repository, so steps repeat some code. Change every copy.
- No `jq`. Read API fields with `sed` or `grep`.
- It must work on macOS and Linux, so avoid GNU-only and BSD-only options.
- Never overwrite or delete the user's local commits, branches or files.
- Every wait and poll has an upper bound.
- The Agent37 API key and the Claude Code token never appear in command-line
  arguments, logs, output or state files. The API key never goes into a
  sandbox.

## No secrets or personal data

The repository is public. Never commit keys, tokens, private keys, real sandbox
ids, private hostnames or personal email addresses. Tests use obviously fake
values. Commit with your GitHub `noreply` address.

Scan before you push, with [gitleaks](https://github.com/gitleaks/gitleaks):

```sh
gitleaks git --config .gitleaks.toml .
```

## No paid resources

No contribution needs an Agent37 account, and tests must not create, start or
wake a sandbox. If you try a change against real Agent37, you pay for it: delete
what you created and check that it is gone.

## License

Contributions are under the [MIT license](LICENSE).
