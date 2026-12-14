# Agent-operated repository standard

Apply these seven contracts when adding or changing a workflow. A reader can check each criterion from the files.
The optional Luau checker, Verify's `Checks.agentic`, decides the parts named in the Checks column. Run `lute run tools/check-agentic.luau tools/agentic.policy`
from the repository being audited. It prints the cold-context bytes and the skills folder charged, each finding as file:line, rule and failing fact,
then the rerun command, and exits nonzero on any finding or policy refusal.

| Contract | Acceptance criterion | Checks |
| --- | --- | --- |
| Legibility | An agent reading any instruction or tool can tell what it is for and what to do next. Each document has one job and a plain name. Every refusal or check failure prints the failing fact and the next command. Keep every document as simple as possible but no simpler: use the plainest words and the fewest that keep every needed rule, step, exception and check. Delete what an agent does not need, and never drop a constraint to shorten. Before deleting a step, inspect its static and dynamic consumers, commands, examples and tests, and keep the caller contract unless the change explicitly replaces it. | `long-sentence`, `unlisted-doc` |
| Navigability | Every task routes from the root to its owning document, implementation and executable check in at most two local Markdown links each. Each row of the root's “Where things are” table gives a runnable search or exact symbol in backticks. Try the search from a fresh checkout. | `broken-link`, `missing-route`, `route-search` |
| Progressive disclosure | The root names the task and its owner. Procedures live in the linked owner and load only for matching work. Each rule, paraphrased or not, has one owner that other entry points link to, and a failing check wherever repository state can decide it. A directory instruction holds no rule that also applies to its siblings. | `cold-procedure`, `duplicate-sentence` |
| Cold context size | Count raw bytes of the root and every file loaded before task selection. Add the skill descriptions of one skills folder, the directory that holds the `<name>/SKILL.md` folders, such as `.agents/skills` or `.claude/skills`. Sum the descriptions in each folder and charge only the largest sum, because no harness loads both folders. Execute's budget is 4,096 bytes. The policy lists every enabled adapter's auto-loaded files and skills; review it whenever an adapter's loading behaviour changes. | `cold-budget`, `unlisted-skill` |
| Skill design and best practices | Each skill has one job. Its frontmatter is four lines: delimiter, `name` equal to its lowercase hyphenated directory, a one-line `description`, delimiter. The description names the triggering task with “when” in one or two sentences within 240 bytes. The whole file fits 4,096 bytes, starts its procedure at step 1 and has a `## Never` list of prohibited actions. It links to shared owners instead of copying them, and a step links each file in its `references` directory, so detail loads only when needed. Exercise each skill and each changed workflow on a real task, including a failure and recovery. | `skill-frontmatter`, `skill-trigger`, `skill-size`, `skill-procedure`, `skill-reference` |
| Timeless truth | Operating docs describe current behaviour only. Delete a stale instruction when the behaviour changes. A calendar date appears only beside the owner's attributed direction. Release history lives in repository tags. | `calendar-date` |
| Memory | Persistent agent memory, when enabled, is one index of links to repository owners. Check each entry by following its link. Move any independent rule or procedure to its repository owner. | Review: memory lives outside the repository |

## Policy

Write one field and one value per line, with repository-relative paths. Give exactly one `root`, and one `target` per
required route destination. List other auto-loaded files as `cold`, task-scoped instruction files as `doc`, and every
advertised SKILL.md as `skill`. List every other Markdown file reachable from the root as `doc`, or name it
with `exclude` (a path, or a directory ending in `/`) when it is not an instruction, such as research notes or generated
reports. Set a positive `budget` in bytes for the full audit, or `checks routes` to check only
document presence, skill frontmatter, local links and target reachability. Keep the policy with the adopter's gate.

The audit groups the `skill` lines by skills folder and sums the description bytes of each group.
Only the largest group counts toward the `budget`, and two equal groups count once.
A harness discovers skills in one folder, so a skill and its pointer in a second folder never load together.
The `cold-context` line and a `cold-budget` finding name the charged folder and its bytes.
Every other skill rule still covers each listed skill in every folder.

Links are single-line inline links and reference definitions. Routes follow them two deep from the root; the full audit
also checks every listed file's links and heading fragments. Prose excludes headings, tables and fenced code. No prose
sentence repeats across listed files, compared case-folded and whitespace-normalized, and none exceeds 40 words.
A calendar date is an ISO date outside fenced or inline code on a line that does not name the owner. A cold procedure is a
numbered step in the root or a `cold` file. Every SKILL.md beside a listed skill is listed, and its `references` files
are linked from it. A passing run covers the configured inventory; the rest of each criterion needs the maintainer's review.
