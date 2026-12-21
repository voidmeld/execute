# Contributing to Execute

Read [AGENTS.md](AGENTS.md) for contribution and pull request rules.

## Set up

Follow [Validation](docs/VALIDATE.md) to install the pinned tools, the SDK types and the development dependency.
Run those steps again in each new worktree, one worktree at a time.

## Make a change

- Find the owner of the behaviour in the "Where things are" table of AGENTS.md, and read that owner and its spec first.
- Give every new capability a specification that fails without it, and every fix one that fails before it.
- Document each new export in the [API reference](docs/api.md); the public-surface check fails until you do.
- List a new Markdown file in [tools/agentic.policy](tools/agentic.policy) and route it from the root within two links.
- Prefer an additive change. When you must change or remove public surface, say so under Compatibility in the pull request and add the migration step to [Upgrading](docs/UPGRADING.md).
- Keep adopter names, destinations and policy out of code, docs, commits and pull request text.

## Check and submit

Commit, then run the full gate on the clean commit as Validation describes, and paste its result line into the pull request.
Follow the [pull request template](.github/pull_request_template.md).
A list of changed files is not a description.

## Release

A release is the last commit of its pull request. It bumps `version` in [pkg.luau](pkg.luau) and adds the version's section to the [release history](CHANGELOG.md).
Start an entry with **Breaking:** when an existing adopter must act, and give the step in Upgrading.
The repository owner tags the merged commit.

Contributions use the [MIT License](LICENSE).
