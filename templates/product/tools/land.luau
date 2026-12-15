--!strict

local Evidence = require("@execute/tools/lib/land-evidence")
local Failure = require("@execute/tools/lib/land-failure")
local LandHost = require("@execute/tools/lib/land-host")
local Landing = require("@execute/tools/lib/landing")
local Lanes = require("./lanes")
local Peers = require("@execute/tools/lib/lane-peers")
local fs = require("@std/fs")
local process = require("@std/process")

local root = Lanes.repo .. "/" .. Lanes.policy.stateDir
local requireEvidence = false
local evidence: Evidence.Policy = {
	reports = Lanes.policy.stateDir .. "/reports",
	folder = ".ops/evidence",
	branchPrefix = Lanes.policy.branchPrefix,
	upstream = "refs/remotes/origin/" .. Lanes.policy.main,
	visible = { "^src/", "^assets/" },
	interface = { "^src/ui/" },
	motion = { "^assets/animation/" },
	exclude = { "%.md$", "%.verify%.luau?$", "%.spec%.luau?$" },
	devices = { "phone_portrait", "desktop" },
	interfaceDevices = { "phone_landscape", "console" },
	motionDevices = { "phone_landscape", "console" },
	reviews = { "Interface review", "Gamepad" },
	motionWords = { "animat", "motion", "camera", "tween" },
}
local wrote = false
local policy: Landing.Policy = {
	report = if requireEvidence then Evidence.report(evidence, Lanes.deps.run, fs) else nil,
	config = function(_, lane)
		return {
			repo = Lanes.repo,
			worktree = Lanes.trees .. "/" .. lane,
			branch = Lanes.policy.branchPrefix .. lane,
			main = Lanes.policy.main,
			remote = "origin",
			setup = Lanes.setup,
			check = { "lute", "run", "tools/check.luau" },
			release = { "git", "merge", "--ff-only" },
			otherPids = {},
		}
	end,
	lock = function()
		return root .. "/land.lock"
	end,
	queue = function()
		return root .. "/land-queue"
	end,
	commands = function(config)
		return LandHost.new({
			conflicts = {},
			timeout = function()
				return 1800
			end,
			summary = Failure.brief,
			releaseRunning = function()
				return false
			end,
			releaseLog = function()
				return root .. "/release.log"
			end,
		}, config)
	end,
	peers = function()
		return Peers.real(Lanes.peers, Lanes.trees)
	end,
	markers = function()
		return { claimed = root .. "/doing", landing = root .. "/landing" }
	end,
	progress = function(line)
		wrote = true
		print(line)
	end,
}
local ok, output = Landing.command(policy, Lanes.repo, process.args)
if not wrote then
	print(output)
end
process.exit(if ok then 0 else 1)
