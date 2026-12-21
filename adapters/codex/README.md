# Codex adapter

Use Codex as an interactive helper or as a queued secondary harness.

## In a session

Send the [brief](../../docs/helper-brief.md) to an available agent through its native task or message control.
Keep one writer per thread. Use the same thread to receive the commit, inspect the result, or clarify scope.
If a sandbox blocks an operation, return the blocker to the lead.
Codex loads `AGENTS.md` and discovers skills under `.agents/skills/`, the shared files of the [agent harness layout](../../docs/api/product-kit.md#agent-harness-layout).

## As a secondary harness

For queued lanes, declare the command line with [`cli-harnesses`](../../tools/lib/cli-harnesses.luau) in the product's `tools/lanes.luau`:

```luau
local Harnesses = require("@execute/tools/lib/cli-harnesses")

local secondary = Harnesses.codex({
	command = "codex",
	models = { heavy = "<large model id>", medium = "<mid model id>", light = "<small model id>" },
	efforts = { heavy = "high" },
})
```

The host then runs `codex exec --dangerously-bypass-approvals-and-sandbox -m <model> -C <worktree> --output-last-message <lane>.last-message -` with the brief on standard input.
It adds `-c model_reasoning_effort=<level>` when the tier has one.

- Codex keeps `.git` read-only inside its workspace sandbox, so a sandboxed helper cannot commit or run checks that start processes. The packaged harness therefore bypasses the sandbox: declare it only with the owner's consent.
- Pass the worktree's real path through `worktree(tree)`. The sandbox refuses a writable root reached through a symbolic link.
- The final chat message is saved beside the helper's `<lane>.txt` report. When Codex exits with a missing or incomplete report, the tick and the lane status show both paths and keep the files.
- `--approve-for-me` cannot be combined with `--sandbox`, so a hand-built command line picks one.
- Output that names a usage limit, a rate limit or HTTP 429 marks the harness exhausted, and new starts wait `retrySeconds` or until the reset the message names.

[Dispatching capped lanes](../../docs/api/lanes.md#dispatching-capped-lanes) covers tiers, caps and the ledger.
The helper brief also sets what a Codex helper may never merge, approve or grade.
