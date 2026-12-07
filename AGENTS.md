# Execute maintainer guide

Execute supplies operating documents and optional Luau tools for agent work.
It owns reusable procedures. Adopters own authority, product policy and host operations.
This file owns contribution rules. The [README](README.md) maps the repository.

First action: identify the contract for the assigned change in the README task table.
Read only that contract and its consumers. For a first use, follow the [operating guide](docs/OPERATING.md).
The [adopter template](AGENTS.template.md) governs an adopter only after its values and grants are filled.

## Rules

- Apply the [agentic standard](docs/AGENTIC-STANDARD.md) when changing a workflow. Read it for that task.
- Keep adopter identities, destinations, credentials, policy and milestones out of this repository.
- Preserve authority, recovery and evidence requirements when simplifying procedures.
- Follow the workflow standard before removing machinery.
- Write tools in Luau. Start maintained source with `--!strict`. Use no explicit `any` or type assertions.
- Add no code comments except compiler directives and required license notices.
- Inject Git, filesystem, clock and process operations. A module grants no authority to invoke them.
- Do not stop or reconfigure resources owned by another session.

## Repository

Use a pull request to `main` and the required `Gate` check.
Do not push directly to `main` or bypass a failed check.
Use author and committer `voidmeld <158495725+voidmeld@users.noreply.github.com>` without attribution trailers.
Keep history append-only unless the repository owner authorizes a rewrite.

## Where things are

| Task | Search from the root | Owner |
| --- | --- | --- |
| Change a workflow or its audit | `rg -n 'cold-context' tools` | [Standard](docs/AGENTIC-STANDARD.md), [checker](tools/check-agentic.luau), [spec](tools/agentic.verify.luau) |
| Change an extension or operator tool | `rg -n '<symbol>' extensions tools docs/api.md` | [API and examples](docs/api.md) |
| Change a dispatch mode | `rg -n 'dispatch-mode' tools/lib` | [Modes](docs/quality-loop.md#dispatch-modes), [tool](tools/lib/lane-operations.luau), [spec](tools/lane-operations.verify.luau) |
| Validate a contribution | `rg -n 'producers' tools/gate.luau` | [Gate commands](docs/VALIDATE.md) |
