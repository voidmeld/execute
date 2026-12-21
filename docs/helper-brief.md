# Helper brief

When you assign part of a backlog item to a helper, choose a part you can check on its own and send one brief.

- **Outcome.** The owner asked for “[owner's request]”. Your part is complete when [result someone can observe]. For a fix, it starts from [the measured number] and ends at [its bar].
- **Scope.** Start at [base commit] on [branch] in [worktree]. Edit [paths] and use [assigned runtime] on [model tier].
- **Check.** Run [focused command] and try [action]. You should see [expected result]. Before you return, run [the landing's own check].
- **Return.** Send the commit and describe what you checked and what you saw. If you're blocked, report the last result and what you need to continue. Check in by [time or event].

The project's `AGENTS.md` says who may push and who may release. Before running the fast check, the lead
reviews the helper's change together with the rest of the changes for that item.

Lane prompts list the installed package skills. Load the matching skill and follow its pointer to the instructions at the consumer's pin.

A helper never merges or approves a pull request in any repository and never grades its own art or visual candidate. The operator reviews the evidence, grades the candidate, and handles pull request approval and merge under the repository's grants.

## Model tier

Every brief names one tier: `model: heavy`, `model: medium` or `model: light`. The tier names how much reasoning the task needs.
A host maps the three tiers to each harness's current large, mid and small models, and keeps the tiers in step across harnesses so a lane that falls through to another harness gets a model of the same class. When a harness releases a newer model of a tier, raise that tier. Put judgment-heavy work on `heavy`: one extra review round costs more than a smaller model saves.

| Tier | Work |
| --- | --- |
| heavy | Design, art or visual judgment, cross-cutting code, and any change that is costly if wrong. |
| medium | Well-specified code, restacks with conflicts, and scenario runs that need modest judgment. |
| light | One-step mechanical work. |

A brief may add one `effort: <level>` line to pick this lane's reasoning effort, for example `effort: high` for a hard design call or
`effort: low` for a mechanical restack. It overrides the harness's per-tier effort. `high`, `medium` and `low` work on every
built-in harness, so a host that falls through several harnesses keeps the lane's choice; other levels only reach harnesses that accept them.

## Report summary

A helper's report starts with a summary block of at most eight lines, so the operator reads the verdict before
the detail:

```text
Verdict: ready|blocked|finding
Commits: <ids and subjects, or none>
Checks: <each command with its exit code>
Frames: <paths, or none>
Unproven: <claims no check covered, or none>
Next: <the one move for the operator>
```

Use one exact verdict line with a single space after the colon and no trailing text. Each summary field appears once and has a value.
The [report reader](../tools/lib/lane-reports.luau) exposes these eight lines through `Reports.summary(report)`.
Projects using [landing evidence](api/product-kit.md#landing-evidence) reserve the remaining two lines for applicable review results or a clip exception.

Detail follows after a blank line. The landing refuses to enqueue a lane whose report lacks the block, and the
helper's final message repeats it.
