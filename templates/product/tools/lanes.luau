--!strict

local Ops = require("@execute/tools/lib/lane-operations")
local Peers = require("@execute/tools/lib/lane-peers")
local process = require("@std/process")

local setup = { "lute", "pkg", "install", "--vendor", "--locked" }
local policy: Ops.Policy = {
	stateDir = ".ops/lanes",
	defaultMode = "solo",
	resource = "workbench",
	slots = function()
		return 1
	end,
	caps = { minimum = 15 * 60, maximum = 8 * 3600 },
	main = "main",
	branchPrefix = "lane/",
	owners = { roots = {}, orphanAge = 6 * 3600, markers = "doing", nativeClaims = true },
	setup = setup,
}
local peers: Peers.Policy = { helpers = {}, resources = {} }
local deps = Ops.host({
	primary = { engine = "primary", models = { heavy = "heavy", medium = "medium", light = "light" }, native = true },
	peers = peers,
	landCommand = { "lute", "run", "tools/land.luau" },
	executable = function()
		return nil
	end,
})
local common = deps.run({ "git", "rev-parse", "--path-format=absolute", "--git-common-dir" }, ".")
local repo = assert(common:match("^(.*)/%.git%s*$"), "run from the product checkout")
local trees = repo .. "-worktrees"

if process.args[1]:match("[^/]+$") == "lanes.luau" then
	local action, target, note = Ops.action(process.args)
	assert(
		action ~= "mode" or target ~= "delegated" or #Ops.secondaries(deps) > 0,
		"delegated mode needs a secondary harness: declare secondary in tools/lanes.luau, then rerun lute run tools/lanes.luau mode delegated"
	)
	Ops.run(policy, action, repo, trees, deps, target, note)
end

return { policy = policy, deps = deps, repo = repo, trees = trees, peers = peers, setup = setup }
