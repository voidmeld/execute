--!strict
local fs = require("@std/fs")
local LandQueue = require("./land-queue")
local Load = require("./host-load")
local Reports = require("./lane-reports")
local Rules = require("./lane-rules")
type Policy = Rules.Policy
type Context = Rules.Context
local function slotHolders(active: { [string]: boolean }): string
	local names = {}
	for name, holds in active do
		if holds then
			table.insert(names, name)
		end
	end
	table.sort(names)
	return if #names == 0 then "requested slots exceed pool capacity" else "slots held by " .. table.concat(names, ", ")
end
local function urgent(file: string): boolean
	local body = "\n" .. fs.readFileToString(file):lower() .. "\n"
	return body:find("\n[ \t]*production fix:[ \t]*%S") ~= nil or body:find("\nblocks:[ \t]*ship[ \t\r]*\n") ~= nil
end
local function blockers(lanes: Context): { string }
	local policy, root, deps = lanes.policy, lanes.root, lanes.deps
	local now = deps.now()
	local store = Reports.store(root)
	local unread, stale = policy.unreadSeconds or 900, policy.unresolvedSeconds or 14400
	local resolved = LandQueue.enqueuedOrLanded(root .. "/land-queue")
	local lines = {}
	for _, name in store.names() do
		if resolved[name] == "landed" then
			continue
		end
		local file = root .. "/reports/" .. name .. ".txt"
		local modified = if deps.modified then deps.modified(file) else fs.metadata(file).modified:toSeconds()
		local age = if modified then now - modified else 0
		if age <= math.min(unread, stale) then
			continue
		end
		local body = store.report(name)
		if body and body ~= "" then
			if age > unread and store.marker(name) ~= store.digest(body) then
				table.insert(lines, name .. "\tunread report: lanes read " .. name)
			elseif age > stale and not resolved[name] then
				table.insert(lines, name .. "\treported: enqueue or continue " .. name)
			end
		end
	end
	table.sort(lines)
	return lines
end
local function releaseDir(policy: Policy, repo: string): string
	return repo .. "/" .. (policy.releaseDir or policy.stateDir .. "/release")
end
local function pressure(lanes: Context): string?
	local policy, deps = lanes.policy, lanes.deps
	if policy.landingFirst == false or not deps.load then
		return nil
	end
	local release = if deps.releaseRunning
		then deps.releaseRunning()
		else fs.exists(releaseDir(policy, lanes.repo) .. "/running")
	if release or LandQueue.inspect(lanes.root .. "/land-queue", deps.identity).alive then
		local sample = deps.load()
		if Load.high(sample) then
			return (if release then "release" else "landing") .. " running, " .. Load.describe(sample)
		end
	end
	return nil
end
return { slotHolders = slotHolders, urgent = urgent, blockers = blockers, releaseDir = releaseDir, pressure = pressure }
