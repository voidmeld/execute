# API reference

Each page describes the public API of a group of Luau modules: what each call accepts, what it returns and how it can fail.
The public-surface check requires an entry in these pages for every exported member and type of a module listed in `tools/public-surfaces.luau`.
The [module reference](api/modules.md) lists every export of the host modules by module, and names the topical page for each module documented there instead.

| Task | Reference |
| --- | --- |
| Start a product repo, work it in solo mode and check live evidence | [Product kit](api/product-kit.md#product-kit), [landing evidence](api/product-kit.md#landing-evidence) |
| Start a Roblox project wired into the optional ecosystem libraries | [Ecosystem scaffold](../extensions/roblox/docs/ECOSYSTEM.md#start-a-project) |
| Seat the operator and print the next move | [Product seat](api/product-kit.md#product-seat), [operator brief](api/operator.md#operator-brief), [operator process](api/operator.md#operator-process) |
| Check a feature map against the acceptance ledger, or split the ledger across files | [Feature map](api/product-kit.md#feature-map) |
| Move a product to a new pin | [Repin](UPGRADING.md#repin) |
| Install package skills and carry dependency notices | [Packages](api/packages.md) |
| Queue, watch and dispatch parallel worktrees | [Lanes](api/lanes.md#lanes), [capped lanes](api/lanes.md#dispatching-capped-lanes) |
| Prepare an isolated checkout, or serve commit snapshots to an open editor | [Worker setup](api/lanes.md#worker-setup), [workspace bootstrap](api/lanes.md#workspace-bootstrap), [twin checkout](api/lanes.md#twin-checkout) |
| Land reviewed lanes through one queue and limit concurrent checks | [Landing](api/landing.md#reviewed-landings-on-a-posix-host), [check slots](api/landing.md#machine-wide-check-slots) |
| Promote one commit through ordered channels with stall supervision | [Channel promotion](api/release.md#channel-promotion) |
| Take one commit through channels with a resumable record and a dry run | [Release pipeline](api/release.md#release-pipeline) |
| Verify frozen files or run independent place builds and uploads concurrently | [Release helpers](api/release.md#frozen-files-and-independent-place-jobs) |
| Plan a release, journal it, time its phases and record its verdict and outcome | [Release plan](api/release.md#release-plan), [phase timing](api/release.md#phase-timing), [release outcomes](api/release.md#release-outcomes) |
| Publish Roblox places, one or many, check an Open Cloud key first, and smoke-test the result | [Publish targets](api/roblox.md#publish-targets), [Open Cloud](api/roblox.md#open-cloud) |
| Publish a frozen place under receipts, reconcile a lost upload or self-test published places | [Prepared publish](api/roblox.md#prepared-publish), [cloud self-test](api/roblox.md#cloud-self-test) |
| Keep Studio windows and Rojo servers connected | [Workbench](api/roblox.md#workbench) |
| Reopen a Studio place already synced to its Rojo server, with no panel clicks | [Rojo endpoint](api/roblox.md#rojo-endpoint) |
| Find calls, choose checks for changed files and reuse passed checks | [Source checks](api/checks.md) |
| Refuse new type errors, cache generated files or audit a feature table | [Analysis ratchet](api/checks.md#analysis-ratchet), [derived outputs](api/checks.md#derived-outputs), [feature matrix](api/checks.md#feature-matrix) |
| Check license, comments and links in a project | [Repository checks](api/checks.md#repository-checks) |
| Merge Markdown tables row by row when branches change different rows | [Row merge driver](api/checks.md#row-merge-driver) |
