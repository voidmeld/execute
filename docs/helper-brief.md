# Helper brief

Assign an independently checkable slice in one brief:
- **Outcome**: Owner request, observable completion bar, and baseline -> target number for fixes.
- **Scope**: Base commit, branch, worktree, editable paths, assigned runtime, and [model tier](#model-tier).
- **Check**: Focused check command, user action/expected result, and landing check before return.
- **Return**: Commit, what was checked/observed (or blocker + last result), and check-in time.

Load installed package skills listed in lane prompts. Helpers never push, release, merge/approve PRs, or grade their own visual candidates.

## Model tier

Every brief sets `model: heavy|medium|light` (and optional `effort: high|medium|low` overriding per-tier effort):

| Tier | Work |
| --- | --- |
| heavy | Design, visual/art judgment, cross-cutting code, costly-if-wrong changes. |
| medium | Well-specified code, conflict restacks, modest-judgment scenario runs. |
| light | One-step mechanical work. |

## Report summary

Start reports with a <= 8-line summary block (repeated in the helper's final message; validated by `Reports.summary` in [lane-reports.luau](../tools/lib/lane-reports.luau), with 2 spare lines for [landing evidence](api/product-kit.md#landing-evidence) reviews/clip excuses):

```text
Verdict: ready|blocked|finding
Commits: <ids and subjects, or none>
Checks: <each command with its exit code>
Frames: <paths, or none>
Unproven: <claims no check covered, or none>
Next: <the one move for the operator>
```
