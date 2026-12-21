# Upgrading

Follow the section for each release between your pin and the new one, oldest first. A release with no section needs only the [repin](#repin).
The [release history](../CHANGELOG.md) lists what each release changed and marks breaking changes.

## Repin

REPIN

## 0.50.0

### Harness layout and Verify v0.15.0

For a product on the kit at `v0.49.0`, set `rev` to `v0.50.0` for `execute` and to `v0.15.0` for `verify` in `pkg.luau`.
In `.config.luau`, set the aliases to `./.lpm/execute@v0.50.0` and `./.lpm/verify@v0.15.0`.
In `lint.config.luau`, change `.lpm/verify@v0.11.0/` to `.lpm/verify@v0.15.0/` in all five rule paths.
In `tools/check.luau`, change the tools path to `.lpm/execute@v0.50.0/tools/`.
Change `/blob/v0.49.0/` to `/blob/v0.50.0/` in the pinned guide links of AGENTS.md, STATE.md, OPERATOR.md and FEATURES.md.
Run `lute pkg install --vendor`, then `lute run .lpm/execute@v0.50.0/tools/package-skills.luau`.
Write `CLAUDE.md` holding the one line `@AGENTS.md`. Move anything else an existing `CLAUDE.md` holds to AGENTS.md or its owner document first.
Add the line `cold CLAUDE.md` below `root AGENTS.md` in `tools/agentic.policy`.
Replace any `.claude` line in `.gitignore` with the three lines above, then run `git add .claude/skills CLAUDE.md`.
Copy the “Scenario checks” section from a scratch scaffold's ACCEPTANCE.md, and move each retained live run to `.ops/evidence/<run>/`.
Run `lute run tools/check.luau`. Its `cold-context` line now ends with the charged skills folder.
The check also runs the product's specs on the new Verify. Fix a spec it fails from [Verify's release history](https://github.com/voidmeld/verify/blob/v0.15.0/CHANGELOG.md).
Commit `pkg.luau`, `pkg.lock.luau`, the pointers and the edited files together.

## 0.49.0

### Split acceptance ledger

For a product whose `tools/burndown.luau` calls `Checklist.ledger` itself, move the Execute pin and alias to this revision and repeat the install steps.
Replace `tools/burndown.luau` with the scratch scaffold's file. The seat reads a split ledger with no change.
To split, follow the Rows section of the scratch ACCEPTANCE.md and list each ledger file as `doc` in `tools/agentic.policy`.
Then run `lute run tools/burndown.luau` and `lute run tools/check.luau`.

### Feature map check

For an existing product, move the Execute pin and alias to this revision and repeat the install steps.
In `tools/check.luau`, update the pinned tools path and add the `check-features.luau` line after `check-agentic.luau`.
Add an `Acceptance rows` column to each feature table and cite every ledger ID, or pass the product's own headers as flags.
In `tools/seat.luau`, add the `checklist-host` require and the `features` reader from the scratch file.
List each pillar file as `doc` in `tools/agentic.policy`.
Run `lute run tools/check.luau` and map each row it names until it passes.

## 0.48.0

### Solo mode commands

For a product whose `tools/lanes.luau` accepts only `status`, `read` and `wait`, move the Execute pin and alias to this revision and repeat the install steps.
Update the pinned tools path in `tools/check.luau` and the pinned guide links in AGENTS.md, STATE.md and OPERATOR.md.
Replace `tools/lanes.luau` with the scratch scaffold's file, keeping the product's own slots, caps, trunk and harnesses, and copy `tools/land.luau`.
In `tools/seat.luau`, add the `mode` reader and the `retry` move from the scratch file.
Add `target tools/land.luau` to `tools/agentic.policy`, and copy the landing link from the scratch “Take the seat” row into AGENTS.md.
Copy the Implementation paragraph into STATE.md and the solo loop sentence into OPERATOR.md from the scratch documents.
Commit, push `main` to `origin` and run `lute run tools/check.luau`, then `lute run tools/lanes.luau mode`, which prints `solo`.
Land the next change with `admit`, `claim`, `land enqueue` and `tick` instead of a direct push.

## 0.47.2

### Agentic policy

For a product whose `tools/check.luau` has no `check-agentic` line, move the Execute pin and alias to this revision and repeat the install steps.
Copy `tools/agentic.policy` from the scratch scaffold. In `tools/check.luau`, update the pinned tools path and add the `check-agentic.luau` line after `check-no-any.luau`.
Replace the “Product CEO” section of AGENTS.md with the scratch “Where things are” table. Begin each dated STATE.md direction entry with `Owner:`.
Add the product's own documents, auto-loaded files and skills to the policy as described above. Fix each finding until the check passes.

## 0.47.1

### Shared Luau standards

For existing products, merge the two package pins and aliases, strict settings, `stylua.toml`, `lint.config.luau`, `tools/agentic.policy` and `tools/check.luau` from the scratch scaffold.
Keep product-specific checks and grants. Run the install steps above and require `lute run tools/check.luau` in AGENTS.md and CI before landing.
