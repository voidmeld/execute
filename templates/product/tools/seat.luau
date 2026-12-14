--!strict

local Brief = require("@execute/tools/lib/operator-brief")
local ChecklistHost = require("@execute/tools/lib/checklist-host")
local Lanes = require("./lanes")
local Ops = require("@execute/tools/lib/lane-operations")
local Reports = require("@execute/tools/lib/lane-reports")
local Seat = require("@execute/tools/lib/product-seat")
local fs = require("@std/fs")
local process = require("@std/process")

local inbox = process.env.PRODUCT_SUPERVISOR_INBOX
local policy, deps = Lanes.policy, Lanes.deps
local lanes: Brief.Lanes = {
	repo = Lanes.repo,
	stateDir = policy.stateDir,
	trees = Lanes.trees,
	branchPrefix = policy.branchPrefix,
	trunk = "origin/" .. policy.main,
	markers = "doing",
	quietAfter = 1800,
	capSeconds = function(cap)
		return Ops.capSeconds(policy.caps, cap)
	end,
	moves = {
		continue = "check the worker and worktree for {lane} before resuming",
		review = "lute run tools/lanes.luau read {lane}, then review the proof",
		stop = "review {lane} against its cap and brief",
		retry = "fix {lane} in its worktree, pass lute run tools/check.luau there, then lute run tools/land.luau enqueue {lane}",
		restack = "check the base of {lane} against the trunk and rerun its checks after restacking",
		claim = "check ownership of {lane} and locate its brief",
		landing = "compare the landing log of {lane} with the trunk before recovery",
		finish = "confirm {lane} on the trunk before clearing its marker",
		discard = "verify {lane} has no remaining work before cleanup",
	},
}
local sources = Seat.sources(lanes, {
	brief = {
		run = deps.run,
		now = deps.now,
		modified = assert(deps.modified),
		created = assert(deps.created),
		identity = deps.identity,
	},
	reports = Reports.store(lanes.repo .. "/" .. policy.stateDir),
	read = function(path)
		return fs.readFileToString(if path:sub(1, 1) == "/" then path else lanes.repo .. "/" .. path)
	end,
	mode = function()
		return Ops.dispatchMode(lanes.repo .. "/" .. policy.stateDir, policy.defaultMode)
	end,
	features = function()
		return ChecklistHost.featureMap(lanes.repo, "ACCEPTANCE.md", { "FEATURES.md", "features/" })
	end,
}, inbox)
print(Brief.compose(sources, "check BACKLOG.md and use the live product against the references in STATE.md", 8))
