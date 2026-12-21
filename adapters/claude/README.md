# Claude adapter

Use Claude Code as the primary session, as a helper inside that session, or as a queued secondary harness.

## In a session

Give the [brief](../../docs/helper-brief.md) to an assigned agent or session. Use native background tasks for long checks.
Read the result on completion and send it to the lead. If the session requires a permission decision, leave it with the holder.
Claude Code loads `CLAUDE.md` and discovers skills under `.claude/skills/`: the [agent harness layout](../../docs/api/product-kit.md#agent-harness-layout) keeps both in step with the shared files.

## As a secondary harness

For queued lanes, declare the command line with [`cli-harnesses`](../../tools/lib/cli-harnesses.luau) in the product's `tools/lanes.luau`:

```luau
local Harnesses = require("@execute/tools/lib/cli-harnesses")

local secondary = Harnesses.claude({
	models = { heavy = "<large model id>", medium = "<mid model id>", light = "<small model id>" },
	efforts = { heavy = "high" },
})
```

The host then runs `claude -p --model <model> --dangerously-skip-permissions --output-format text --add-dir <worktree>` in the lane's worktree.
It adds `--effort <level>` when the tier has one, sends the brief on standard input and saves standard output as the lane's report.

- The harness reports as engine `claude-cli`, so it can sit beside a native Claude primary in one ledger.
- The command runs without permission prompts. Declare it only with the owner's consent, and keep each lane in its own worktree.
- Set `command` when the executable is not `claude` on the path, and `worktree(tree)` when the tool must open a different path than the ledger records.
- Output that names a usage limit, a rate limit or HTTP 429 marks the harness exhausted. New starts wait `retrySeconds`, one hour by default, or until an earlier reset the message names.
- A report without the [summary block](../../docs/helper-brief.md#report-summary) is refused at landing, so the brief must ask for it.

[Dispatching capped lanes](../../docs/api/lanes.md#dispatching-capped-lanes) covers tiers, caps and the ledger.
The helper brief also sets what a Claude helper may never merge, approve or grade.
