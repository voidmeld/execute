# Execute maintainer guide

Execute supplies operating documents and optional Luau tools for agent work.
It owns reusable procedures. Adopters own authority, product policy and host operations.
This file owns contribution rules. The [README](README.md) maps the repository.

First action: identify the contract for the assigned change in the README task table.
Read only that contract and its consumers. For a first use, follow the [operating guide](docs/OPERATING.md).
The [adopter template](templates/AGENTS.template.md) governs an adopter only after its values and grants are filled.

## Rules

- Apply the [agentic standard](docs/AGENTIC-STANDARD.md) when changing a workflow. Read it for that task.
- Keep adopter identities, destinations, credentials, policy and milestones out of this repository.
- Preserve authority, recovery and evidence requirements when simplifying procedures.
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
| Change a workflow or its audit | `rg -n 'budget' tools/agentic.policy` | [Standard](docs/AGENTIC-STANDARD.md), [checker](tools/check-agentic.luau), [spec](tools/agentic.verify.luau) |
| Change an extension or operator tool | `rg -n '^## ' docs/api` | [API index](docs/api.md), [module reference](docs/api/modules.md), [surface list](tools/public-surfaces.luau) |
| Change the product kit, the ecosystem scaffold or a pin | `rg -n 'rev = ' extensions/roblox/ecosystem/pins.luau` | [Product kit](docs/api/product-kit.md), [ecosystem](extensions/roblox/docs/ECOSYSTEM.md), [upgrading](docs/UPGRADING.md) |
| Change release or publishing | `rg -n '^## ' docs/api/release.md docs/api/roblox.md` | [Release](docs/api/release.md), [Roblox](docs/api/roblox.md) |
| Change a dispatch mode | `rg -n 'dispatch-mode' tools/lib` | [Modes](docs/quality-loop.md#dispatch-modes), [tool](tools/lib/lane-operations.luau), [spec](tools/lane-operations.verify.luau) |
| Validate a contribution | `rg -n 'producers' tools/gate.luau` | [Gate commands](docs/VALIDATE.md) |
