# Codex adapter

Send the [brief](../../docs/helper-brief.md) to an available agent through its native task or message control.
Keep one writer per thread. Use the same thread to receive the commit, inspect the result, or clarify scope.
If a sandbox blocks an operation, return the blocker to the lead.

For queued lanes, a secondary harness runs `codex exec -m <model> -C <worktree> --output-last-message <report> -`
with the brief on standard input. Pass the worktree's real path: the sandbox refuses a writable root reached
through a symbolic link. Codex keeps `.git` read-only inside its workspace sandbox, so a sandboxed helper cannot
commit; with the owner's consent add `--dangerously-bypass-approvals-and-sandbox`, which also lets it run checks
that start processes. `--approve-for-me` cannot be combined with `--sandbox`.

A helper never merges or approves a pull request in any repository and never grades its own art or visual candidate. The operator reviews the evidence, grades the candidate, and handles pull request approval and merge under the repository's grants.
