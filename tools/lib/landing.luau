--!strict
local LandQueue = require("./land-queue")
local Lanes = require("../../extensions/luau/lanes")
local Lock = require("./land-lock")
local Peers = require("./lane-peers")
local Land = {}
export type Policy = {
	config: (string, string, string?) -> Lanes.Landing,
	lock: (string) -> string,
	queue: (string) -> string,
	commands: (Lanes.Landing) -> Peers.Commands,
	peers: (Lanes.Landing) -> Peers.Source,
}
function Land.run(policy: Policy, config: Lanes.Landing, commands: Peers.Commands?, peers: Peers.Source?): string
	local lane = assert(config.worktree:match("([^/]+)$"))
	return Lock.with(policy.lock(config.repo), lane, function()
		local host = commands or policy.commands(config)
		local source = peers or policy.peers(config)
		return Lanes.land(config, {
			run = function(argv, cwd)
				return host.run(argv, cwd, source)
			end,
			pause = source.pause,
			releaseRunning = host.releaseRunning,
			waitForPoll = host.waitForPoll,
		})
	end)
end

function Land.push(policy: Policy, config: Lanes.Landing, commands: Peers.Commands?): string
	return Lock.with(policy.lock(config.repo), "push", function()
		local host = commands or policy.commands(config)
		while host.releaseRunning() do
			host.waitForPoll()
		end
		local function run(argv: { string }): string
			local result = host.run(argv, config.repo)
			assert(result.exitcode == 0, table.concat(argv, " ") .. ": " .. result.stderr)
			return (result.stdout:gsub("[\r\n]+$", ""))
		end
		local main = "refs/heads/" .. config.main
		local function cleanHead(): string
			assert(run({ "git", "symbolic-ref", "HEAD" }) == main, "expected primary main")
			assert(run({ "git", "status", "--porcelain" }) == "", "primary has uncommitted changes")
			return run({ "git", "rev-parse", "HEAD" })
		end
		local commit = cleanHead()
		run(config.check)
		assert(cleanHead() == commit, "primary moved during guardrails")
		run({ "git", "push", "--no-follow-tags", "--", config.remote, commit .. ":" .. main })
		return commit
	end)
end

Land.USAGE = 'usage: land [enqueue | --] <lane> ["ship reason"] | push'

function Land.command(policy: Policy, home: string, args: { string }): (boolean, string)
	local action = args[2]
	local index = if action == "enqueue" or action == "--" then 3 else 2
	local lane, reason = args[index], args[index + 1]
	if not lane or #args > index + 1 or (action == "push" and reason ~= nil) then
		return false, Land.USAGE
	end
	local ok, result = pcall(function()
		assert(lane:match("^[%w][%w_%.%-]*$"), "invalid lane name")
		local config = policy.config(home, lane, reason)
		if action == "enqueue" then
			return "QUEUED " .. LandQueue.enqueue(policy.queue(config.repo), lane, reason)
		elseif action == "push" then
			return "PUSHED " .. config.main .. " " .. Land.push(policy, config)
		end
		return "LANDED " .. lane .. " " .. Land.run(policy, config)
	end)
	return ok, if ok then result else "FAIL " .. lane .. ": " .. tostring(result)
end

return Land
