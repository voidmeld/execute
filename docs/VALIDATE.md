# Validate Execute

Run these commands from the Execute source checkout to install the pinned tools and development dependency.

```sh
rokit install
lute setup
lute pkg install --vendor --locked
```

[Specs](../tools/spec.luau) use Verify's `it`, `expect` and `describe`. Use `inDirectory(name, prefix, body)` for a case with a temporary directory.
[Host fixtures](../tools/test-host.luau) accept injected Git and filesystem operations. [Test doubles](../tools/test-double.luau) provide fixed responses and an in-memory store with optional write failures.
Run one file or all fast checks while editing.

```sh
lute run tools/gate.luau --file extensions/luau/scoped-checks.verify.luau
lute run tools/gate.luau --tier fast
```

If you add or remove a specification, run `lute run tools/check-test-manifest.luau --write`.
If you change a public export, update the [API reference](api.md) page that owns it and, for a new module, the [surface list](../tools/public-surfaces.luau).

If the `bloat` check fails, shorten or split the file. Lower a ratchet in the [policy](../tools/bloat.policy) when its file shrinks, and explain any raised number in the pull request.

Commit your changes, then run `lute run tools/gate.luau` with a clean worktree. The full gate also tests a fresh clone.
Its `ecosystem-scaffold` check needs network access: it installs the pinned libraries into a scratch project.
The pins are compared with the newest releases outside the gate. When that [scheduled check](../.github/workflows/ecosystem-pins.yml) fails, read its run summary, run `lute run tools/check-ecosystem-pins.luau --write` and commit the bump on its own.
If a check fails, read its output under `.lute/tmp/execute-gate/`. Use `--only <producer>`, `--file <spec>`,
or `--name <text>` to rerun the relevant check while fixing the problem. Commit the fix and run the full gate on the new commit.

Keep the tested commit unchanged through integration. Include the full Gate result in the
pull request. A changed specification must run through Verify.

## Source checks

| Area | Implementation | Check |
| --- | --- | --- |
| Product kit | [scaffold](../tools/scaffold-product.luau), [planner](../tools/lib/product-scaffold.luau), [seat](../tools/lib/product-seat.luau), [lanes](../templates/product/tools/lanes.luau), [landing](../templates/product/tools/land.luau), [seat command](../templates/product/tools/seat.luau) | [scaffold and command spec](../tools/product-scaffold.verify.luau), [seat spec](../tools/product-seat.verify.luau) |
| Product checks | [command](../templates/product/tools/check.luau), [agentic policy](../templates/product/tools/agentic.policy), [bloat policy](../templates/product/tools/bloat.policy), [format](../templates/product/stylua.toml), [lint](../templates/product/lint.config.luau), [configuration](../templates/product/config.luau), [comments](../tools/check-comments.luau) | [product check spec](../tools/product-scaffold.verify.luau) |
| Acceptance | [ledger](../templates/ACCEPTANCE.template.md), [checklist](../tools/lib/checklist.luau), [file reader](../tools/lib/checklist-host.luau), [command](../tools/checklist-burndown.luau), [burn-down](../templates/product/tools/burndown.luau) | [checklist spec](../tools/checklist.verify.luau), [reader spec](../tools/checklist-host.verify.luau) |
| Feature map | [map](../templates/FEATURES.template.md), [checklist](../tools/lib/checklist.luau), [command](../tools/check-features.luau) | [checklist spec](../tools/checklist.verify.luau), [command spec](../tools/checklist-host.verify.luau) |
| call-scanner | [module](../extensions/luau/call-scanner.luau) | [delegate spec](../tools/verify-delegates.lute.verify.luau) |
| config-source | [module](../extensions/luau/config-source.luau) | [spec](../extensions/luau/config-source.verify.luau) |
| impacted-groups | [module](../extensions/luau/impacted-groups.luau) | [spec](../extensions/luau/impacted-groups.verify.luau) |
| lane-hygiene | [module](../extensions/luau/lane-hygiene.luau) | [spec](../extensions/luau/lane-hygiene.verify.luau) |
| pass-records | [module](../extensions/luau/pass-records.luau) | [spec](../extensions/luau/pass-records.verify.luau) |
| register-limit | [module](../extensions/luau/register-limit.luau) | [delegate spec](../tools/verify-delegates.lute.verify.luau) |
| scoped-checks | [module](../extensions/luau/scoped-checks.luau) | [spec](../extensions/luau/scoped-checks.verify.luau) |
| silent-fallbacks | [module](../extensions/luau/silent-fallbacks.luau) | [delegate spec](../tools/verify-delegates.lute.verify.luau) |
| source-scan | [module](../extensions/luau/source-scan.luau) | [delegate spec](../tools/verify-delegates.lute.verify.luau) |
| unit-reuse | [module](../extensions/luau/unit-reuse.luau) | [spec](../extensions/luau/unit-reuse.verify.luau), [real Git spec](../tools/unit-reuse.lute.verify.luau) |
| impact inputs | [pins](../extensions/luau/pin-links.luau), [scan roots](../extensions/luau/scan-roots.luau), [projects](../extensions/roblox/project-links.luau) | [pin spec](../extensions/luau/pin-links.verify.luau), [scan spec](../extensions/luau/scan-roots.verify.luau), [project spec](../extensions/roblox/project-links.verify.luau) |
| worker-setup | [module](../extensions/luau/worker-setup.luau) | [spec](../extensions/luau/worker-setup.verify.luau) |
| open-cloud | [module](../extensions/roblox/open-cloud.luau) | [spec](../extensions/roblox/open-cloud.verify.luau) |
| Worktrees | [worker setup](../extensions/luau/worker-setup.luau), [bootstrap](../tools/lib/workspace-bootstrap.luau), [twin checkout](../tools/lib/twin-checkout.luau) | [worktree spec](../extensions/luau/worktree.lute.verify.luau), [bootstrap spec](../tools/workspace-bootstrap.verify.luau), [twin spec](../tools/twin-checkout.lute.verify.luau) |
| Landing | [landing](../tools/lib/landing.luau), [markers](../tools/lib/lane-markers.luau) | [landing spec](../tools/landing.verify.luau), [killed command spec](../tools/landing-killed.lute.verify.luau), [markers spec](../tools/lane-markers.verify.luau) |
| Landing evidence | [policy](../tools/lib/land-evidence.luau), [summary](../tools/lib/lane-reports.luau) | [evidence spec](../tools/land-evidence.verify.luau), [packaged commands](../tools/product-scaffold.verify.luau) |
| Ecosystem scaffold | [pins](../extensions/roblox/ecosystem/pins.luau), [starter files](../templates/product/ecosystem/default.project.json), [workflow](../templates/product/ci.yml) | [pin check](../tools/check-ecosystem-pins.luau), [scaffold check](../tools/check-ecosystem-scaffold.luau), [scaffold spec](../tools/product-scaffold.verify.luau), [scheduled run spec](../tools/ecosystem-pins.lute.verify.luau) |
| Repin | [command](../tools/repin.luau), [planner](../tools/lib/repin.luau) | [repin spec](../tools/repin.verify.luau) |
| Optional ecosystem lint | [selector](../extensions/roblox/ecosystem/rules.luau), [lint config](../extensions/roblox/ecosystem/lint.config.luau) | [scaffold spec](../tools/product-scaffold.verify.luau) |
| Lane operations | [operations](../tools/lib/lane-operations.luau), [example](../examples/lanes.luau) | [operations spec](../tools/lane-operations.verify.luau), [helper spec](../tools/lane-helpers.lute.verify.luau) |
| Lane hygiene host | [host](../tools/lib/lane-hygiene-host.luau) | [host spec](../tools/lane-hygiene-host.lute.verify.luau) |
| Processes | [process trees](../tools/lib/lane-process.luau), [command results](../tools/lib/command-result.luau), [result check](../tools/check-command-results.luau) | [tree spec](../tools/lane-process.lute.verify.luau), [result spec](../tools/command-result.lute.verify.luau), [landing spec](../tools/landing-killed.lute.verify.luau) |
| Antigravity harness | [harness](../tools/lib/antigravity-harness.luau), [helper](../tools/antigravity-helper.luau) | [harness spec](../tools/antigravity-harness.verify.luau) |
| Operator | [brief](../tools/lib/operator-brief.luau), [process](../tools/lib/operator-process.luau), [branch age](../tools/lib/branch-age.luau) | [brief spec](../tools/operator-brief.verify.luau), [summary spec](../tools/operator-summary.verify.luau), [process spec](../tools/operator-process.verify.luau), [branch age spec](../tools/branch-age.verify.luau) |
| Check scheduling and reuse | [check-pool](../tools/lib/check-pool.luau), [host-load](../tools/lib/host-load.luau) | [check-pool spec](../tools/check-pool.lute.verify.luau), [host-load spec](../tools/host-load.verify.luau) |
| Analysis, derived files and feature matrix | [ratchet](../tools/lib/analysis-ratchet.luau), [derived cache](../tools/lib/derived-cache.luau), [matrix](../tools/lib/feature-matrix.luau) | [ratchet spec](../tools/analysis-ratchet.verify.luau), [cache spec](../tools/derived-cache.verify.luau), [matrix spec](../tools/feature-matrix.verify.luau) |
| Repository growth | [command](../tools/check-bloat.luau), [checker](../tools/lib/bloat-check.luau), [policy](../tools/bloat.policy) | [bloat spec](../tools/check-bloat.lute.verify.luau) |
| Link anchors | [destinations](../tools/lib/markdown-destination.luau) | [anchor spec](../tools/markdown-destination.lute.verify.luau) |
| Status feed | [status-feed](../tools/lib/status-feed.luau) | [status-feed spec](../tools/status-feed.verify.luau) |
| Storage | [slots](../tools/lib/ops-slots.luau), [retention](../tools/lib/ops-retention.luau) | [storage spec](../tools/ops-storage.verify.luau), [slot range spec](../tools/ops-slots.lute.verify.luau) |
| Promotion | [promotion](../tools/lib/promotion.luau) | [promotion spec](../tools/promotion.lute.verify.luau), [remote cache spec](../tools/promotion.verify.luau) |
| Release pipeline | [pipeline](../tools/lib/release-pipeline.luau) | [pipeline spec](../tools/release-pipeline.lute.verify.luau) |
| Release evidence | [journal](../tools/lib/release-journal.luau), [outcome](../tools/lib/release-outcome.luau) | [journal spec](../tools/release-journal.verify.luau), [outcome spec](../tools/release-outcome.verify.luau) |
| Release plan and timing | [plan](../tools/lib/release-plan.luau), [phase timing](../tools/lib/phase-timing.luau), [ship example](../examples/ship.luau), [single-place example](../examples/release-single-place.luau) | [plan spec](../tools/release-plan.verify.luau), [timing spec](../tools/phase-timing.verify.luau) |
| Place transactions | [transaction](../extensions/roblox/place-transaction.luau), [candidate](../tools/lib/release-candidate.luau) | [crash spec](../extensions/roblox/place-transaction.verify.luau), [candidate and retention spec](../tools/release-candidate.lute.verify.luau) |
| Prepared publish and self-test | [prepared publish](../extensions/roblox/prepared-publish.luau), [self-test](../extensions/roblox/cloud-selftest.luau) | [publish spec](../extensions/roblox/prepared-publish.verify.luau), [self-test spec](../extensions/roblox/cloud-selftest.lute.verify.luau) |
| Workbench | [workbench](../extensions/roblox/workbench.luau) | [workbench spec](../extensions/roblox/workbench.verify.luau) |
| Publishing to places | [targets](../extensions/roblox/publish-targets.luau), [smoke](../extensions/roblox/publish-smoke.luau) | [targets spec](../extensions/roblox/publish-targets.verify.luau), [smoke spec](../extensions/roblox/publish-smoke.verify.luau) |
| Repository checks | [configuration](../tools/checks-config.luau), [syntax policy](../tools/check-no-any.luau), [license](../tools/check-license.luau), [leakage](../tools/check-leakage.luau), [surface list](../tools/public-surfaces.luau) | [gate](../tools/gate.luau), [syntax probes](../tools/type-policy.verify.luau), [flag spec](../tools/repository-checks.verify.luau) |
