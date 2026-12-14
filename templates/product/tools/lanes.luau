--!strict

local Ops = require("@execute/tools/lib/lane-operations")
local process = require("@std/process")

local policy: Ops.Policy = {
	stateDir = ".ops/lanes",
	resource = "workbench",
	slots = function()
		return 1
	end,
	caps = { minimum = 15 * 60, maximum = 8 * 3600 },
	main = "main",
	branchPrefix = "lane/",
	owners = { roots = {}, orphanAge = 6 * 3600, markers = "doing", nativeClaims = true },
}
local deps = Ops.host({
	primary = { engine = "primary", models = { heavy = "heavy", medium = "medium", light = "light" }, native = true },
	peers = { helpers = {}, resources = {} },
	landCommand = { "false" },
	executable = function()
		return nil
	end,
})
local common = deps.run({ "git", "rev-parse", "--path-format=absolute", "--git-common-dir" }, ".")
local repo = assert(common:match("^(.*)/%.git%s*$"), "run from the product checkout")
local trees = repo .. "-worktrees"

if process.args[1]:match("[^/]+$") == "lanes.luau" then
	local action, target, note = Ops.action(process.args)
	assert(action == "status" or action == "read" or action == "wait", "use lanes.luau status, read LANE or wait")
	Ops.run(policy, action, repo, trees, deps, target, note)
end

return { policy = policy, deps = deps, repo = repo, trees = trees }
