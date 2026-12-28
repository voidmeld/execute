--!strict

local Surface = require("@verify/src/checks/surface")

export type Callable = { prefix: string, entry: string }

local load: (string) -> unknown = require
local tables: { { string } } = {
	{ "AttributeAccess", "extensions/luau/attribute-access" },
	{ "CallScanner", "extensions/luau/call-scanner" },
	{ "ConfigSource", "extensions/luau/config-source" },
	{ "ImpactedGroups", "extensions/luau/impacted-groups" },
	{ "LaneHygiene", "extensions/luau/lane-hygiene" },
	{ "PassRecords", "extensions/luau/pass-records" },
	{ "PinLinks", "extensions/luau/pin-links" },
	{ "RegisterLimit", "extensions/luau/register-limit" },
	{ "ScopedChecks", "extensions/luau/scoped-checks" },
	{ "ScanRoots", "extensions/luau/scan-roots" },
	{ "SilentFallbacks", "extensions/luau/silent-fallbacks" },
	{ "SourceScan", "extensions/luau/source-scan" },
	{ "CommandFake", "extensions/luau/command-fake" },
	{ "GitBatch", "extensions/luau/git-batch" },
	{ "PlaceJobs", "extensions/roblox/place-jobs" },
	{ "ToolBinaries", "extensions/luau/tool-binaries" },
	{ "UnitReuse", "extensions/luau/unit-reuse" },
	{ "WorkerSetup", "extensions/luau/worker-setup" },
	{ "OpenCloud", "extensions/roblox/open-cloud" },
	{ "CloudSelfTest", "extensions/roblox/cloud-selftest" },
	{ "PlaceEvidence", "extensions/roblox/place-evidence" },
	{ "PlacePublication", "extensions/roblox/place-publication" },
	{ "PlaceReceipt", "extensions/roblox/place-receipt" },
	{ "PlaceTransaction", "extensions/roblox/place-transaction" },
	{ "PreparedPublish", "extensions/roblox/prepared-publish" },
	{ "PublishSmoke", "extensions/roblox/publish-smoke" },
	{ "ProjectLinks", "extensions/roblox/project-links" },
	{ "PublishTargets", "extensions/roblox/publish-targets" },
	{ "RojoEndpoint", "extensions/roblox/rojo-endpoint" },
	{ "Workbench", "extensions/roblox/workbench" },
	{ "AnalysisRatchet", "tools/lib/analysis-ratchet" },
	{ "AntigravityHarness", "tools/lib/antigravity-harness" },
	{ "BloatCheck", "tools/lib/bloat-check" },
	{ "BranchAge", "tools/lib/branch-age" },
	{ "CommandResult", "tools/lib/command-result" },
	{ "CheckPool", "tools/lib/check-pool" },
	{ "Runner", "tools/lib/check-runner" },
	{ "ChecklistHost", "tools/lib/checklist-host" },
	{ "Checklist", "tools/lib/checklist" },
	{ "CheckoutCheck", "tools/lib/checkout-check" },
	{ "CliHarnesses", "tools/lib/cli-harnesses" },
	{ "DerivedCache", "tools/lib/derived-cache" },
	{ "FeatureMatrix", "tools/lib/feature-matrix" },
	{ "HostLoad", "tools/lib/host-load" },
	{ "LandConflicts", "tools/lib/land-conflicts" },
	{ "Evidence", "tools/lib/land-evidence" },
	{ "LandFailure", "tools/lib/land-failure" },
	{ "LandHost", "tools/lib/land-host" },
	{ "LandLock", "tools/lib/land-lock" },
	{ "LandQueue", "tools/lib/land-queue" },
	{ "Landing", "tools/lib/landing" },
	{ "LaneMarkers", "tools/lib/lane-markers" },
	{ "LaneObjectives", "tools/lib/lane-objectives" },
	{ "LaneOperations", "tools/lib/lane-operations" },
	{ "LanePeers", "tools/lib/lane-peers" },
	{ "LaneProcess", "tools/lib/lane-process" },
	{ "LaneReports", "tools/lib/lane-reports" },
	{ "MarkdownDestination", "tools/lib/markdown-destination" },
	{ "OperatorBrief", "tools/lib/operator-brief" },
	{ "Process", "tools/lib/operator-process" },
	{ "OpsFiles", "tools/lib/ops-files" },
	{ "OpsRetention", "tools/lib/ops-retention" },
	{ "OpsSlots", "tools/lib/ops-slots" },
	{ "PackageNotices", "tools/lib/package-notices" },
	{ "PackageSkills", "tools/lib/package-skills" },
	{ "PhaseTiming", "tools/lib/phase-timing" },
	{ "ProductLint", "tools/lib/product-lint" },
	{ "ProductScaffold", "tools/lib/product-scaffold" },
	{ "ProductSeat", "tools/lib/product-seat" },
	{ "Promotion", "tools/lib/promotion" },
	{ "ReleaseCandidate", "tools/lib/release-candidate" },
	{ "ReleaseJournal", "tools/lib/release-journal" },
	{ "ReleaseOutcome", "tools/lib/release-outcome" },
	{ "ReleasePipeline", "tools/lib/release-pipeline" },
	{ "ReleasePlan", "tools/lib/release-plan" },
	{ "Repin", "tools/lib/repin" },
	{ "RevisionFiles", "tools/lib/revision-files" },
	{ "RowMerge", "tools/lib/row-merge" },
	{ "StallState", "tools/lib/stall-state" },
	{ "StatusFeed", "tools/lib/status-feed" },
	{ "TwinCheckout", "tools/lib/twin-checkout" },
	{ "WorkspaceBootstrap", "tools/lib/workspace-bootstrap" },
}
local functions: { { string } } = {
	{ "CheckResult", "tools/lib/check-result" },
	{ "LandBatch", "tools/lib/land-batch" },
	{ "LandPrecheck", "tools/lib/land-precheck" },
	{ "LaneHygieneHost", "tools/lib/lane-hygiene-host" },
	{ "LaneQuota", "tools/lib/lane-quota" },
	{ "LaneWait", "tools/lib/lane-wait" },
	{ "ReleaseVerdict", "tools/lib/release-verdict" },
}

local packages: { Surface.Package } = {}
for _, row in tables do
	local prefix, path = row[1], row[2]
	table.insert(packages, {
		prefix = prefix,
		entry = path .. ".luau",
		load = function(): unknown
			return load("../" .. path)
		end,
	})
end
local callables: { Callable } = {}
for _, row in functions do
	table.insert(callables, { prefix = row[1], entry = row[2] .. ".luau" })
end

return table.freeze({ packages = packages, callables = callables })
