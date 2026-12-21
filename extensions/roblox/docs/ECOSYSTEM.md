# The Voidmeld ecosystem

The Voidmeld ecosystem is an optional set of Luau libraries for Roblox products.
Execute and this extension work without it. A product that adopts it stays thin over the libraries: it uses a library module where one fits and fixes friction in that library by pull request.

| Library | Owns |
| --- | --- |
| [Compose](https://github.com/voidmeld/compose) | Scenes, ownership and design documents: hierarchy, placement, variants, stages, inputs and runtime rendering |
| [Facet](https://github.com/josha/Facet) | Interface design on Compose |
| [Play](https://github.com/voidmeld/play) | Reusable game systems |
| [Generate](https://github.com/voidmeld/generate) | Asset content end to end: briefs, generation, review, provenance, delivery and readback |
| [Verify](https://github.com/voidmeld/verify) | Tests, scenarios and evidence |

## Compose designs and Generate

A Compose design decides what goes where. Generate makes the meshes, textures, materials, clips and audio that a design places.
They meet at semantic asset IDs: a design node names one, and a Generate manifest maps it to a delivered asset.
A design holds no prompts or raw geometry. A brief holds no layout, variant or stage.
The nodes that need content become the list of briefs. Changing a layout edits a design; changing a look runs a brief again.

## Start a project

Run the scaffold from an Execute checkout at the release you want to pin, and name a new directory.

```sh
lute run tools/scaffold-product.luau <directory> --execute=<rev> --roblox-ecosystem
cd <directory>
git init -b main
rokit install
lute setup
lute pkg install --vendor
lute run .lpm/execute@<rev>/tools/package-skills.luau
git add -A
lute run tools/check.luau
```

The last command prints `Product checks passed` on the new project before any product code exists.
It needs network access once, to fetch the pinned Roblox type definitions named in `tools/roblox-types.lock.luau`.
Then fill the bracketed values and follow the [product kit](../../../docs/api/product-kit.md#product-kit) to seat the operator.

The scaffold writes the product kit plus these parts:

| Part | Files | What it gives you |
| --- | --- | --- |
| Pins | `pkg.luau`, `.config.luau` | Compose, Facet and Play as dependencies, and Verify, Execute and Generate as development dependencies, each with its alias |
| Rojo project | `default.project.json` | Play and Facet under `ReplicatedStorage.Packages`, one Compose under Facet, and no Lute-only path |
| Runtime | `src/server`, `src/client`, `src/shared` | A server entry that admits a remote through Play and holds a profile session, a client entry that mounts a Facet app, and one shared module |
| Proof | `src/shared/Starter.verify.luau`, `scenarios/`, `tools/place-boot.luau` | A Verify spec, a scenario with checkpoints and the four named device profiles, and a headless build and boot of the place |
| Assets | `generate/briefs/`, `docs/ASSETS.md` | One example Generate brief, a spec that keeps briefs valid, and asset rules to fill in |
| Operations | `tools/`, `.github/`, `docs/PLACE.md` | The check, landing, lane, seat and burn-down commands, a CI workflow, the pull request template and a policy that routes every scaffolded document |

The starter holds no game content. The runtime entries are the host setup, so the generated lint config exempts those two files from the Play and Facet boundary rules.
The generated policy keeps the [product kit's budget](../../../docs/api/product-kit.md#product-checks) with the libraries' skill descriptions counted.
The scenario declares what a Studio run must reach. Run it in Studio before claiming anything a player sees.

## Pins

[pins.luau](../ecosystem/pins.luau) is the one place Execute records the library releases a new project starts on.
Each entry holds the release tag and the commit that tag named when it was recorded.
Compose follows Facet: its pin is the revision that Facet release declares, so the place holds a single Compose.

Execute's gate runs `tools/check-ecosystem-scaffold.luau`, which needs network access.
It first refuses any tag that no longer names its recorded commit. It then scaffolds a project from the working tree, installs the pins and runs the project's check.
Last, it makes four broken edits and requires the check to reject each one.

`tools/check-ecosystem-pins.luau` compares the pins with the newest release tags and is not part of the gate, so a library release never fails an unrelated pull request.
A scheduled workflow runs it and fails with the update command when a pin is behind. `--write` moves the tags and commits in the file. It refuses a tag that moved upstream unless `--accept-moved` is also passed.

A scaffolded product pins tags, and its committed `pkg.lock.luau` records each package's content digest.
A tag moved upstream therefore fails `lute pkg install --vendor --locked` instead of changing what the product runs. Pin a full commit where a tag is not trusted.
In a product, move a pin with the [repin command](../../../docs/UPGRADING.md#repin). The product check refuses a lock that resolves one package at two revisions.

## Lint rules

A new project gets the ecosystem lint config from the scaffold above.
For an existing project, merge [lint.config.luau](../ecosystem/lint.config.luau) into the project root and adjust its host setup paths.
Preserve product ignores, rule options and local checks. Pass local rule paths as the third argument to `Ecosystem.rulepaths`.

The [selector](../ecosystem/rules.luau) reads direct and development pins from `pkg.luau` and matches the GitHub sources in the table above.
It resolves each pin through its literal alias in `.config.luau` at `.lpm/<name>@<rev>` or `packages/<name>`.
Run the product's locked install before linting from the root. Fix a missing mount or mismatched alias before retrying.
Review the shipped rules at every pin change. Unpinned libraries, unrelated dependencies and stale revisions supply no automatic rules.

With `Ecosystem.rulepaths(manifest, fs, localRules)`, pass the manifest's `package` table and the standard filesystem module.
The result preserves local rules first and appends the remaining installed paths in sorted order.
Run `lute run tools/check.luau` to check registration, imports and the product source.
For [landing evidence](../../../docs/api/product-kit.md#landing-evidence), select interface designs with `interface` and configure review keys such as `Facet review` and `Gamepad`.
