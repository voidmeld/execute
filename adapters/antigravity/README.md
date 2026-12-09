# Antigravity adapter

Run a queued lane as a conversation in the Antigravity desktop app. The app must be running and signed in.
Each conversation shows in the app's conversation list under the title the adapter gives it.

[`tools/antigravity-helper.luau`](../../tools/antigravity-helper.luau) is the secondary harness command:

```sh
lute run tools/antigravity-helper.luau <workdir> <report> <model> [--workspace <dir>]... [--title <text>] [--timeout <seconds>] [--poll <seconds>] < brief.txt
```

The command does five things:

1. It reads the brief from standard input. It reads the local language server's port and session token from
   `~/.gemini/antigravity/daemon/hub_<port>.json`. It keeps the token in memory and sends it only as a request header to
   `127.0.0.1`. It never prints, logs or stores the token.
2. It starts a conversation bound to the workdir and to each `--workspace`, and checks that the server bound
   exactly those folders. With the app's terminal sandbox on, the agent writes only inside bound folders.
3. It sends the brief on the chosen model. `flash_lite`, `flash` and `pro` resolve through the app's own tier
   list. A model id such as one from the app's model picker is passed through.
4. It polls until the conversation and every subagent conversation it started are idle. The same final message
   must then hold for two polls, or four once the conversation has started subagents, because a subagent's report
   reaches the parent a moment after the subagent goes idle. Then it writes that message to the report and exits 0.
5. When a step waits for a decision in the app, the conversation fails, Antigravity stops answering or
   `--timeout` passes, it writes a report summary instead and exits 1. On a timeout or `SIGTERM` it first
   cancels the conversation.

If the app is not running, the command refuses before it starts anything and exits 3.
A model with no quota left exits 1 and prints `antigravity quota exhausted for <model>; resets at <time>`.
The harness's exhaustion detector reads that line, and the tick holds new starts until the reset.

Declare it as the secondary harness with [`antigravity-harness`](../../tools/lib/antigravity-harness.luau):

```luau
local Antigravity = require("@execute/tools/lib/antigravity-harness")

local secondary = Antigravity.harness({
	script = ".lpm/execute@<commit>/tools/antigravity-helper.luau",
	models = { heavy = "gemini-4-neon-xhigh", medium = "gemini-4-hydrogen-tiered-high", light = "gemini-3.5-flash-lite" },
	extra = function(tree: string): { string }
		return { "--workspace", "/path/to/repository/.git", "--timeout", "14400" }
	end,
})
```

`models` defaults to explicit Gemini ids: Neon at maximum thinking for heavy, the tiered Hydrogen model for medium and
Flash Lite for light. The `pro` alias can fall back to a lighter model when its target is not offered, so pin ids.
`extra` receives the lane's worktree and returns more arguments for that lane. A linked worktree keeps its Git
metadata in the repository's common Git directory. Bind that directory with `--workspace` when a helper must
commit, because the sandbox otherwise keeps it read-only.

The [helper brief](../../docs/helper-brief.md) sets what a helper may never merge, approve or grade.
