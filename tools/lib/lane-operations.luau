--!strict
local Ops = require("./ops-util")
local fs = require("@std/fs")
local Files = require("./ops-files")
local LandQueue = require("./land-queue")
local LaneProcess = require("./lane-process")
local waitForLane = require("./lane-wait")
local Reports = require("./lane-reports")
local Rules = require("./lane-rules")
local Briefs = require("./lane-briefs")
local Owners = require("./lane-owners")
local Capacity = require("./lane-capacity")
local Cycle = require("./lane-cycle")
local Continuation = require("./lane-continuation")
local Queue = {
	model = Rules.api.model,
	effort = Rules.api.effort,
	secondaries = Rules.api.secondaries,
	capRule = Rules.api.capRule,
	capSeconds = Rules.api.capSeconds,
	classify = Rules.api.classify,
	dispatchMode = Rules.api.dispatchMode,
	relaneName = Rules.api.relaneName,
}
export type Models = Rules.Models
export type Efforts = Rules.Efforts
export type NativeHarness = Rules.NativeHarness
export type Harness = Rules.Harness
export type Memory = Rules.Memory
export type Policy = Rules.Policy
export type LandingPause = Rules.LandingPause
export type Caps = Rules.Caps
export type Idle = Rules.Idle
export type ResourceProcess = Rules.ResourceProcess
export type Status = Rules.Status
export type Observation = Rules.Observation
export type Deps = Rules.Deps
local USAGE =
	"usage: lanes mode [solo|hands|delegated] | tick [--dry-run] | status | wait [--block [--timeout <s>]] | read LANE | admit BRIEF | claim LANE | prompt LANE | close PID | continue LANE NOTE | relane LANE"
function Queue.action(argv: { string }): (string, string?, string?)
	if argv[2] == "wait" and argv[3] == "--block" then
		local seconds = tonumber(argv[5] or "")
		assert(
			#argv == 3 or (#argv == 5 and argv[4] == "--timeout" and seconds and seconds >= 0 and seconds < math.huge),
			USAGE
		)
		return "wait", "--block", argv[5]
	end
	if argv[2] == "mode" and (#argv == 2 or #argv == 3) then
		return "mode", argv[3], nil
	end
	if #argv == 4 and argv[2] == "continue" then
		return "continue", argv[3], argv[4]
	end
	if #argv == 3 and argv[2] == "tick" and argv[3] == "--dry-run" then
		return "preview", nil, nil
	end
	if
		#argv == 3
		and (
			argv[2] == "admit"
			or argv[2] == "read"
			or argv[2] == "claim"
			or argv[2] == "close"
			or argv[2] == "prompt"
			or argv[2] == "relane"
		)
	then
		return argv[2], argv[3], nil
	end
	assert(#argv == 2 and (argv[2] == "tick" or argv[2] == "status" or argv[2] == "wait"), USAGE)
	return argv[2], nil, nil
end
function Queue.run(
	policy: Policy,
	action: string,
	repo: string,
	trees: string,
	deps: Deps,
	target: string?,
	note: string?
)
	assert(deps.primary.engine:match(Ops.LANE_NAME), "expected a primary harness name")
	local named: { [string]: boolean } = { [deps.primary.engine] = true }
	for _, harness in Queue.secondaries(deps) do
		assert(
			harness.engine:match(Ops.LANE_NAME) and not named[harness.engine],
			"expected a distinct secondary harness name"
		)
		named[harness.engine] = true
	end
	assert(policy.resource:match("^[%w_]+$"), "invalid brief resource header")
	local caps = policy.caps
	assert(not policy.reportedIdleSeconds or policy.reportedIdleSeconds > 0, "expected positive reported idle interval")
	assert(
		not policy.landingPause or (policy.landingPause.keep >= 0 and policy.landingPause.keep % 1 == 0),
		"expected a nonnegative whole number of helpers to keep during a landing"
	)
	assert(
		policy.pruneContinuations == nil
			or policy.pruneContinuations == "landed"
			or policy.pruneContinuations == "missing",
		"expected pruneContinuations to be landed or missing"
	)
	assert(
		caps.minimum >= 60 and caps.minimum <= caps.maximum and caps.maximum < math.huge,
		"expected lane cap bounds of at least one minute"
	)
	assert(not caps.open or (caps.open >= caps.maximum and caps.open < math.huge), "expected a finite open cap")
	assert(
		(policy.unreadSeconds or 0) >= 0 and (policy.unresolvedSeconds or 0) >= 0 and (policy.startInterval or 0) >= 0,
		"expected nonnegative lane intervals"
	)
	local root = repo .. "/" .. policy.stateDir
	if action == "mode" and not target then
		deps.print(Queue.dispatchMode(root, policy.defaultMode))
		return
	end
	if action == "wait" then
		waitForLane(
			root,
			assert(deps.wait, "supply a wait function"),
			deps.print,
			if target == "--block"
				then {
					timeout = tonumber(note or ""),
					now = deps.now,
					release = Capacity.releaseDir(policy, repo),
					identity = deps.identity,
				}
				else nil
		)
		return
	end
	if action == "status" or action == "preview" then
		Cycle.cycle(policy, repo, trees, root, action, deps)
		return
	end
	if action == "read" then
		deps.print(Reports.acknowledge(Reports.store(root), assert(target, USAGE)))
		return
	end
	if action == "prompt" then
		deps.print(Briefs.helperPrompt(policy, repo, trees, root, assert(target, USAGE), deps))
		return
	end
	if action == "admit" then
		local problem = Briefs.admit(policy, repo, assert(target, USAGE), deps)
		assert(not problem, problem)
		return
	elseif action == "close" then
		local problem = Owners.close(policy, trees, root, LaneProcess.parsePid(assert(target, USAGE)), deps)
		assert(not problem, problem)
		return
	end
	assert(
		action == "tick" or action == "continue" or action == "claim" or action == "mode" or action == "relane",
		USAGE
	)
	fs.createDirectory(root .. "/queue", { makeParents = true })
	fs.createDirectory(root .. "/reports", { makeParents = true })
	local lock = root .. "/tick.lock"
	local function drainLandings(restack: LandQueue.Restack?)
		local revision = deps.revision
		LandQueue.drain(
			root .. "/land-queue",
			repo,
			deps.land,
			deps.print,
			deps.identity,
			if revision
				then function(lane: string): string?
					return revision(repo, "refs/heads/" .. policy.branchPrefix .. lane)
				end
				else nil,
			restack,
			policy.maxBatch,
			if deps.branchCreated
				then function(lane: string): number?
					return assert(deps.branchCreated)(repo, policy.branchPrefix .. lane)
				end
				else nil,
			function(lane: string): string?
				local tree = trees .. "/" .. lane
				local attached, head = pcall(deps.run, { "git", "symbolic-ref", "--quiet", "HEAD" }, tree)
				if not attached or head:match("^%s*(.-)%s*$") ~= "refs/heads/" .. policy.branchPrefix .. lane then
					return "its worktree is mid-rebase or off its branch"
				end
				local listed, status =
					pcall(deps.run, { "git", "status", "--porcelain", "--untracked-files=all" }, tree)
				return if listed and status == "" then nil else "its worktree has changes"
			end,
			deps.now
		)
	end
	local acquired, refusal = pcall(function()
		fs.createDirectory(lock)
	end)
	if not acquired then
		if not fs.exists(lock) then
			error(refusal, 0)
		end
		if action == "tick" then
			drainLandings(if policy.restack
				then function(lane: string)
					deps.print(
						("HELD %s: landing hit a rebase conflict while %s was held; restack it by hand"):format(
							lane,
							lock
						)
					)
				end
				else nil)
		end
		error(
			("%s is held by another tick or claim%s; rerun after it finishes, or remove it if neither is running"):format(
				lock,
				if action == "tick" then ", so this tick only started queued landings" else ""
			),
			0
		)
	end
	local claimed: string? = nil
	local ok, problem = pcall(function()
		if action == "mode" then
			assert(target == "solo" or target == "hands" or target == "delegated", USAGE)
			assert(
				target == "delegated" or (policy.owners and policy.owners.nativeClaims and policy.owners.markers),
				"solo and hands require direct claims"
			)
			Files.writeFile(root .. "/dispatch-mode", target .. "\n")
			deps.print(target)
			return
		end
		if action == "claim" then
			assert(
				policy.owners and policy.owners.nativeClaims and policy.owners.markers,
				"native claims not configured"
			)
			local name = assert(target, USAGE)
			assert(name:match(Ops.LANE_NAME), "invalid lane name")
			local limit = policy.maxWaitingLandings
			local waiting = if limit then LandQueue.waiting(root .. "/land-queue") else 0
			assert(
				not limit or waiting <= limit,
				("the landing queue holds %d waiting entries, more than %d; let landing absorb them before claiming %s"):format(
					waiting,
					limit or 0,
					name
				)
			)
			local problem = Briefs.admit(policy, repo, root .. "/queue/" .. name .. ".txt", deps)
			assert(not problem, problem)
			Cycle.cycle(policy, repo, trees, root, action, deps, name)
			claimed = name
			return
		end
		if action == "continue" then
			Continuation.requestContinuation(
				policy,
				repo,
				trees,
				root,
				assert(target, USAGE),
				assert(note, USAGE),
				deps
			)
			deps.print("QUEUED continuation for " .. assert(target))
			return
		end
		if action == "relane" then
			deps.print(Continuation.relane(policy, repo, trees, root, assert(target, USAGE), deps))
			return
		end
		local ticked, failure = pcall(function()
			drainLandings(if policy.restack
				then function(lane: string, reason: string?)
					Continuation.restackAfterConflict(policy, repo, trees, root, lane, deps, reason)
				end
				else nil)
			Cycle.cycle(policy, repo, trees, root, action, deps)
		end)
		local yielded, refusal = pcall(Owners.yieldToLanding, policy, root, deps)
		assert(yielded or ticked, tostring(failure) .. "\n" .. tostring(refusal))
		if not ticked or not yielded then
			error(if ticked then tostring(refusal) else tostring(failure), 0)
		end
	end)
	local starting = Files.readFile(lock .. "/starting")
	if starting then
		error(("check launch of %s before removing %s: %s"):format(starting, lock, tostring(problem)), 0)
	end
	fs.removeDirectory(lock)
	if not ok then
		error(problem, 0)
	end
	if claimed then
		local tree = trees .. "/" .. claimed
		local setup = policy.setup
		if setup then
			local set, failure = pcall(deps.run, setup, tree)
			if not set then
				error(
					("claimed %s, but setup failed in %s: %s; rerun %s there before starting the worker"):format(
						claimed,
						tree,
						tostring(failure),
						table.concat(setup, " ")
					),
					0
				)
			end
		end
		deps.print("CLAIMED " .. claimed)
	end
end
local createHost = require("./lane-host")
export type HostConfig = createHost.HostConfig
Queue.host = createHost
return Queue
