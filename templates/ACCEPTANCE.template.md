# Acceptance ledger

Keep one row per user promise in impact order. Give it a permanent unique ID such as `P-01`.
Link the requirement to its design. Name the unit, threshold and required views in Measure.
Use a scenario identifier such as `walk`, or `new: walk` until the check exists.

- `unmeasured` means no measurement yet.
- `fail` records a measured miss.
- `partial` covers only part of the requirement.
- `source-pass` records passing source, unit or headless checks. Source inspection alone never earns `pass`.
- `pass` requires a live scenario meeting the threshold at every required view. Review its checkpoint frames and motion clips before recording it.

## Scenario checks

Record the scenario command in STATE.md. Give it the row ID, revision, fixture and view.
Run it in the live client on an authorized test destination, first on the trunk and then on the candidate.
Drive the user action, assert the expected result and print the observed number and threshold.
Exit nonzero for a miss or missing capture.

Keep each live run for review in its own evidence directory, `.ops/evidence/<run>/`, named for the run, such as `r17`.
Put the checkpoint frames in its `checkpoints/` directory and the motion clips in its `motion/` directory.
Keep the run's inputs and measurements beside those two directories.

For a pass, cite that run name and both sets of artifacts from the run with space-free references.
For example, use `pass: live=r17 frames=r17/checkpoints/ clips=r17/motion/`.
Other statuses can include a note after a colon. Reopen a row when the proof no longer applies.
Run `lute run tools/burndown.luau` after editing. It checks the citations. A reviewer verifies the artifacts and result.

## Rows

Keep the rows in the table below, or split a long ledger across files.
To split it, replace the table with one local link per ledger file and give each file a table with this header.
Priority then runs in link order, and in row order within each file. IDs stay unique across files.
Every local link in the split index names a ledger file.

| ID | Requirement | Measure | Scenario | Status |
| --- | --- | --- | --- | --- |
| P-01 | [user action and outcome] | [threshold and views] | new: example | unmeasured |
