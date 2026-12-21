# Feature map

Every user-facing feature, grounded in source. Playthrough and QA lanes use this page as their checklist.
Keep it current and timeless: no dates or status narration.

Keep one row per feature under its pillar. When this page grows long, move a pillar's table to `features/<pillar>.md` and link it here.
Name each main source path from the repository root, separated by commas.
Cite the ID of every [acceptance row](ACCEPTANCE.template.md) the feature serves, so each acceptance row appears in at least one feature row.
Name the covering scenario or check, or `none`, and link known issues to the backlog, or write `none`.
The [feature check](../docs/api/product-kit.md#feature-map) reads these tables by their header names and reports each gap as file and line.

## [Pillar]

| Feature | How a user reaches it | Main source | Acceptance rows | Covering check | Known issues |
| --- | --- | --- | --- | --- | --- |
| [feature] | [entry point] | [path] | P-01 | [scenario, check path or none] | [backlog link or none] |
