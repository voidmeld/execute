# Execute

Execute helps a team of agents improve a software project one change at a time. The owner puts requests in priority order.
An agent picks the first ready item in the backlog, makes the change, and checks that it works.
Once the checks pass, the authorized landing process integrates the reviewed change.

Each project supplies two commands. One runs a fast check before a push. The other releases a specific revision.

## Start in your project

1. In your project root, copy [templates/AGENTS.template.md](templates/AGENTS.template.md) to `AGENTS.md` and [templates/BACKLOG.template.md](templates/BACKLOG.template.md) to `BACKLOG.md`.
2. In `AGENTS.md`, list the commands, who may run them, and the rules everyone must follow.
3. Put the owner's first request at the top of `BACKLOG.md`. Follow the [operating guide](docs/OPERATING.md) to make and check that change.

Choose a fast check that tests essential user workflows or public interfaces.
The command must return a nonzero exit status if a check fails. Configure the release command to publish
only the specified revision to the specified destination.

| Task | Where to go |
| --- | --- |
| Set up a product repo for Roblox experiences, hold it to the agentic standard, check acceptance and seat the product CEO | [Product kit](docs/api/product-kit.md#product-kit) |
| Work and land a product's briefs in solo mode from a new scaffold | [Solo mode in a product](docs/api/product-kit.md#solo-mode-in-a-product) |
| Serve Codex, Claude Code and Antigravity from one set of instructions and skills in a product | [Agent harness layout](docs/api/product-kit.md#agent-harness-layout) |
| Check a product's feature map against its acceptance ledger, or split a long ledger across files | [Feature map](docs/api/product-kit.md#feature-map) and [acceptance checks](docs/api/product-kit.md#acceptance-and-scenario-checks) |
| Keep an operation improving a product when the owner has nothing queued | [The six-point process](docs/quality-loop.md#process) |
| Define who the product serves, its mission and the outcomes to judge | [Strategy template](templates/STRATEGY.template.md) |
| Keep the owner's direction and the process through context compaction, a new session or a handoff | [State](docs/quality-loop.md#state) and [its template](templates/STATE.template.md) |
| Seat an operator and keep an unattended operation checking itself | [Operator template](templates/OPERATOR.template.md) |
| Print the next move from live lane, branch and landing state | [Operator brief](docs/api/operator.md#operator-brief) |
| Choose who works the briefs: the operator alone, the operator with light-model hands, or helpers | [Dispatch modes](docs/quality-loop.md#dispatch-modes) |
| Give an independent part of a change to a helper | [Helper brief](docs/helper-brief.md) and [agent adapters](adapters/README.md) |
| Print whether the release was used, the gate exists, the judge is due and simplification is running | [Operator process](docs/api/operator.md#operator-process) |
| Check on a session that seems to have stalled | [Stall check](docs/OPERATING.md#stall-check) |
| Use an optional tool or follow instructions for a particular platform | [Extensions](extensions/README.md) and [Luau API](docs/api.md) |
| Dispatch workers, land reviewed batches and limit concurrent checks | [Lane operations and host configuration](docs/api/landing.md#reviewed-landings-on-a-posix-host) |
| Promote one commit through ordered release channels with stall supervision | [Channel promotion](docs/api/release.md#channel-promotion) |
| Change Execute itself | Read `AGENTS.md` in the source checkout. |

## Optional package install

To use the Luau tools, add Execute to the dependencies in your project's `pkg.luau`.
Replace `<commit>` with the exact commit you want to install.

```luau
execute = { sourceKind = "github", source = "https://github.com/voidmeld/execute", rev = "<commit>" },
```

Use Lute `1.0.1-nightly.20261120` or newer. Run `lute pkg install --vendor` and commit `pkg.lock.luau`.
In `.config.luau`, set the `execute` alias to `"./.lpm/execute@<commit>"` using the same commit.
You can then load a module with `require("@execute/extensions/luau/scoped-checks")`.

End your package installer with `lute run .lpm/execute@<commit>/tools/package-skills.luau`.
Commit the generated pointers with the lock so helpers discover them on their first turn in a fresh worktree.
See [package skills](docs/api/packages.md#package-skills) for discovery and cleanup.

Run the optional [package notices](docs/api/packages.md#package-notices) step to carry full dependency notices into a redistributed build.

The package includes a [Markdown link checker](tools/check-links.luau).
To check your project's links, run `lute run .lpm/execute@<commit>/tools/check-links.luau` from your project root.

Execute uses the [MIT license](LICENSE).
