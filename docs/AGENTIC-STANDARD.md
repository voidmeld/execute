# Agent-operated repository standard

A maintainer applies the seven contracts below by hand when adding a workflow; each criterion can be
checked by reading the files. The optional Luau checker measures the mechanical parts:
`lute run tools/check-agentic.luau tools/agentic.policy`, run from the repository being audited. The command reads files in the
current directory, prints measured bytes and file:line findings, and exits nonzero for violations.

| Contract | Acceptance criterion |
| --- | --- |
| Cold context | Count raw bytes of the root and every instruction file loaded before task selection, plus the bytes of each advertised skill description. Count each configured path once. Execute allows 4,096 bytes. Review the inventory against each enabled agent adapter whenever its loading behaviour changes. |
| Navigation | Each supported task has a route from the root to its owning document, implementation and executable check in at most two local Markdown links each. The root's “Where things are” table supplies an exact symbol or runnable search for each task family. Try the search from a fresh checkout. |
| Progressive disclosure | Root instructions identify the task and its owner. Put procedures in the linked owner and load them only for matching work. Read each directory instruction against its subtree and remove every rule that also applies to siblings. |
| One rule, one place | Give each rule one owner. Link to it from other entry points. Implement a failing check wherever a rule can be decided from repository state. Across instruction files allow zero repeated prose sentences. Review paraphrases by checking who owns each imperative. |
| Skills | Use four frontmatter lines: delimiter, lowercase hyphenated directory name in the name field, single-line description field, delimiter. The description names the triggering task using “when” in one or two sentences and fits in 240 bytes. Keep the entire file within 4,096 bytes. Start the procedure at step 1 and include a Never list of prohibited actions. Link to shared instructions. |
| Timeless truth | Describe current behaviour in operating docs. Delete a stale instruction when the behaviour changes. Admit a calendar date only beside the owner's attributed direction. Use repository tags for release history. |
| Memory | If persistent agent memory is enabled, maintain one index of links to repository owners. Review each entry by following its link. Move any independent rule or procedure to its repository owner. |

## Policy

Use one field and one value per line. Supply exactly one `root` path
and one `target` path per required navigation destination. Set a positive `budget`
in bytes to run the full audit. Set `checks routes` to check document presence, skill
frontmatter, local link destinations and target reachability without an editorial audit. List other auto-loaded
files as `cold`, task-scoped instruction files as `doc`, and every advertised SKILL.md as
`skill`. Paths are repository-relative. Keep the policy with the adopter's gate.

The checker compares case-folded, whitespace-normalized, punctuation-terminated sentences
in prose across the listed files, excluding headings, tables and fenced code. It follows
inline Markdown links and reference definitions on a single line, validates local files and
heading fragments, and checks target reachability. A missing route is reported at root line 1.
A passing run covers the configured inventory. Scope, meaningful triggers, search quality,
paraphrases, current behaviour and memory ownership require the maintainer's review.

Exercise a changed workflow on a task, including a failure and recovery. Before removing a
step, inspect static and dynamic consumers, commands, examples and tests. Preserve the
caller contract unless the change explicitly replaces it.
