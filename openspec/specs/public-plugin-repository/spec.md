# public-plugin-repository Specification

## Purpose

Lets the plugin be published as a public GitHub repository that anyone can install from Orca's community directory, without exposing secrets or causing charges.

## Requirements

### Requirement: No secrets or personal data are published
The repository SHALL NOT contain API keys, tokens, private keys, real sandbox addresses or personal email addresses, in its files or in its Git history.

#### Scenario: Scan before publishing
- **WHEN** the full history is scanned before the repository is first made public
- **THEN** no secret or personal email address is found

#### Scenario: Secret in a later change
- **WHEN** a push or pull request adds a recognizable secret
- **THEN** it is refused or its checks fail

### Requirement: Automation costs nothing
The repository's GitHub workflows SHALL use only features that are free for a public repository, so that no run is charged to the repository owner or to the person who triggered it.

#### Scenario: Pull request from a fork
- **WHEN** someone outside the project opens a pull request
- **THEN** any checks that run incur no charge and receive no repository secret and no write access

#### Scenario: Approval of outside runs
- **WHEN** an outside contributor's pull request would start a workflow
- **THEN** it waits for a maintainer's approval

### Requirement: Permissive license
The repository SHALL be published under the MIT license, stated both in a license file and in the plugin manifest.

#### Scenario: License is detected
- **WHEN** GitHub and Orca read the published repository
- **THEN** both identify it as MIT licensed

### Requirement: Eligible for Orca's community directory
The published repository SHALL meet Orca's requirements for automatic listing in its community directory.

#### Scenario: Release is listed
- **WHEN** a version tag is pushed to the public repository carrying the plugin topic
- **THEN** the directory lists the plugin at that version

#### Scenario: No implied endorsement
- **WHEN** a person reads the plugin's name, description or README
- **THEN** it is clear that the plugin is unofficial, is not endorsed by Agent37 or Orca, and creates paid sandboxes on the person's own account
