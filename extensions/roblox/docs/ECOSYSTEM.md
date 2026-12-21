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

## Lint rules

Run `lute run tools/scaffold-product.luau <directory> --execute=<rev> --roblox-ecosystem` from an Execute checkout.
For an existing project, scaffold into a scratch directory and merge [lint.config.luau](../ecosystem/lint.config.luau) into the project root.
Preserve product ignores, rule options and local checks. Pass local rule paths as the third argument to `Ecosystem.rulepaths`.

The [selector](../ecosystem/rules.luau) reads direct and development pins from `pkg.luau` and matches the GitHub sources in the table above.
It resolves each pin through its literal alias in `.config.luau` at `.lpm/<name>@<rev>` or `packages/<name>`.
Run the product's locked install before linting from the root. Fix a missing mount or mismatched alias before retrying.
Review the shipped rules at every pin change. Unpinned libraries, unrelated dependencies and stale revisions supply no automatic rules.

With `Ecosystem.rulepaths(manifest, fs, localRules)`, pass the manifest's `package` table and the standard filesystem module.
The result preserves local rules first and appends the remaining installed paths in sorted order.
Run `lute run tools/check.luau` to check registration, imports and the product source.
For [landing evidence](../../../docs/api/product-kit.md#landing-evidence), select interface designs with `interface` and configure review keys such as `Facet review` and `Gamepad`.
