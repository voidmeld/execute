# [Project name]

[Describe what users should be able to do with the product.]

## Owner

The owner sets direction, gives taste feedback and decides reserved questions. Their time goes to using the
product, not to managing workers, reviewing code or chasing status. Never ask the owner for status. Make
routine design calls within the owner's directions; owner feedback overrides them. Report only verified
results, briefly.

## Process

Use the live product as an established user, fix the worst thing a user meets, prove it beside a reference,
release, and delete what the fix made unnecessary. The owner's reports come first, then broken basics, then the
judge's ranking, graded from scenario numbers and references. The operator does the work on a workbench, with optional helpers for independent parts that stays open, and a fix starts from a measured number. The
[six points](docs/quality-loop.md#process) are the whole process, and [state file path] holds this project's values
for them. Run `<operator command>` first and do what it prints.

## Work

Pick the first ready item in `BACKLOG.md`. Keep the owner's wording and priority order.
Set a time to check progress while the work is underway. Try the change as a user would,
and mark the item done when you can see the result it calls for. If you're blocked, record
what you need to continue and move on to the next ready item.

## Domain expertise

If the project keeps a reference shelf, read the relevant entry in [shelf path]
before choosing an approach. Every review and QA lane reads its section of
[reviewer's-eye checklist path] by default. The owner's recorded taste and feedback
in [location] take precedence over the shelf and checklist.

## Ecosystem libraries

Stay thin over the ecosystem libraries. Use a library module where one fits, and fix friction in that library by pull request.

| Library | Owns |
| --- | --- |
| Compose | Scenes, ownership and design documents: hierarchy, placement, variants, stages, inputs and runtime rendering |
| Facet | Interface design on Compose |
| Play | Reusable game systems |
| Generate | Asset content end to end: briefs, generation, review, provenance, delivery and readback |
| Verify | Tests, scenarios and evidence |
| Execute | The product operating kit |

A Compose design decides what goes where; Generate makes the meshes, textures, materials, clips and audio it places.
They meet at semantic asset IDs: a design node names one, and a Generate manifest maps it to a delivered asset.
A design holds no prompts or raw geometry. A brief holds no layout, variant or stage.

## Hard rules

- Before every push to `main`, run `<fast guardrail command>` on the commit you plan to push, with a clean worktree. If it fails, fix the problem and rerun the check on the new commit.
- Only [name or role] may push to [main destination], and only through [allowed route].
- Only [name or role] may release the software. Run `<ship command>` from the checked commit on `main` for [allowed destination]. Confirm the version there and check that the change works.
- Never expose credentials. Only [name or role] may [spend money, upload files, make destructive changes, or take other restricted actions].
- Use separate worktrees for concurrent edits. Use only the sessions and resources assigned to you, and preserve unfinished work.
- [Add the project's hard rules here.]

If the owner hasn't filled in the permission for an action, wait before taking it.
