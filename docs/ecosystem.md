# Ecosystem libraries

Products stay thin over these libraries. Use a library module where one fits, and fix friction in that library by pull request.

| Library | Owns |
| --- | --- |
| Compose | Scenes, ownership and design documents: hierarchy, placement, variants, stages, inputs and runtime rendering |
| Facet | Interface design on Compose |
| Play | Reusable game systems |
| Generate | Asset content end to end: briefs, generation, review, provenance, delivery and readback |
| Verify | Tests, scenarios and evidence |
| Execute | The product operating kit |

## Compose designs and Generate

A Compose design decides what goes where. Generate makes the meshes, textures, materials, clips and audio that a design places.
They meet at semantic asset IDs: a design node names one, and a Generate manifest maps it to a delivered asset.
A design holds no prompts or raw geometry. A brief holds no layout, variant or stage.
The nodes that need content become the list of briefs. Changing a layout edits a design; changing a look runs a brief again.
