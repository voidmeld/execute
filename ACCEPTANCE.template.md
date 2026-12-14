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
Exit nonzero for a miss or missing capture. Retain the inputs, measurements, checkpoint frames and motion clips together for review.

For a pass, cite the live run and both sets of artifacts from that run with space-free references.
For example, use `pass: live=r17 frames=r17/checkpoints/ clips=r17/motion/`.
Other statuses can include a note after a colon. Reopen a row when the proof no longer applies.
Run `lute run tools/burndown.luau` after editing. It checks the citations. A reviewer verifies the artifacts and result.

## Rows

| ID | Requirement | Measure | Scenario | Status |
| --- | --- | --- | --- | --- |
| P-01 | [user action and outcome] | [threshold and views] | new: example | unmeasured |
