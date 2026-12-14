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
