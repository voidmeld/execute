# The Voidmeld ecosystem

Optional Luau libraries for Roblox products (Execute works without them):

| Library | Owns |
| --- | --- |
| [Compose](https://github.com/voidmeld/compose) | Scenes, ownership, design documents (hierarchy, placement, variants, stages, inputs, runtime rendering) |
| [Facet](https://github.com/josha/Facet) | Interface design on Compose |
| [Play](https://github.com/voidmeld/play) | Reusable game systems |
| [Generate](https://github.com/voidmeld/generate) | End-to-end asset content (briefs, generation, review, provenance, delivery, readback) |
| [Verify](https://github.com/voidmeld/verify) | Tests, scenarios, evidence |

## Compose designs and Generate

Compose designs decide placement; Generate produces meshes, textures, materials, clips, and audio. They meet at semantic asset IDs (design nodes name IDs; Generate manifests map them to delivered assets). Designs hold no prompts/geometry; briefs hold no layout/variants/stages.

## Start a project

```sh
lute run tools/scaffold-product.luau <dir> --execute=<rev> --roblox-ecosystem
cd <dir> && git init -b main && rokit install && lute setup && lute pkg install --vendor
lute run .lpm/execute@<rev>/tools/package-skills.luau && git add -A && lute run tools/check.luau
```

Needs network once to fetch locked Roblox type definitions (`tools/roblox-types.lock.luau`). Fill bracketed values and follow [product kit](../../../docs/api/product-kit.md#product-kit).

Adds pins (`pkg.luau`, `.config.luau`), `default.project.json` (Play + Facet with single Compose under `ReplicatedStorage.Packages`), starter `src/{server,client,shared}`, `Starter.verify.luau` + `scenarios/` + `tools/place-boot.luau`, `generate/briefs/` + `docs/ASSETS.md`, and `docs/PLACE.md` within the [product check budget](../../../docs/api/product-kit.md#product-checks).

## Pins

[pins.luau](../ecosystem/pins.luau) records release tags and commits (Compose follows Facet). `tools/check-ecosystem-scaffold.luau` verifies tags and scaffolds/checks a fresh project. `tools/check-ecosystem-pins.luau` (`--write`, `--accept-moved`) audits pins on schedule. Move product pins with [repin](../../../docs/UPGRADING.md#repin).

## Lint rules

Merge [lint.config.luau](../ecosystem/lint.config.luau) using [rules.luau](../ecosystem/rules.luau): `Ecosystem.rulepaths(manifest, fs, localRules)` appends sorted installed rules for pinned ecosystem libraries after `localRules`. For [landing evidence](../../../docs/api/product-kit.md#landing-evidence), select interface designs with `interface` and configure review keys (`Facet review`, `Gamepad`).
