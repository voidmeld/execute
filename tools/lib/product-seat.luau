--!strict

local Brief = require("./operator-brief")
local Checklist = require("./checklist")
local Process = require("./operator-process")
local Reports = require("./lane-reports")

export type Host = {
	brief: Brief.Host,
	reports: Reports.Store,
	read: (path: string) -> string,
	mode: (() -> string)?,
	features: (() -> Checklist.FeatureMap)?,
}

local Seat = {}

local function acceptance(read: (path: string) -> string): { Brief.Item }
	local rows = Checklist.ledger({
		path = "ACCEPTANCE.md",
		text = read("ACCEPTANCE.md"),
		read = function(path): string?
			local ok, text = pcall(read, path)
			return if ok then text else nil
		end,
	})
	local items: { Brief.Item } = { { text = Checklist.line("burn-down", Checklist.tally(rows)) } }
	for _, row in rows do
		if row.status ~= "pass" then
			local move = if row.unscripted
				then "build the scenario and measure the trunk"
				elseif row.status == "source-pass" then "run "
					.. row.scenario
					.. " live and review checkpoint frames and motion clips"
				else "measure " .. row.scenario .. " on the trunk and compare it with the threshold"
			table.insert(items, { text = row.id .. " " .. row.status, move = move })
		end
	end
	return items
end

function Seat.sources(lanes: Brief.Lanes, host: Host, inbox: string?): { Brief.Source }
	local cached: { Brief.Branch }? = nil
	local function branches(): { Brief.Branch }
		local found = cached or Brief.branches(lanes, host.brief)
		cached = found
		return found
	end
	local sources: { Brief.Source } = {
		{
			name = "Reports",
			read = function()
				return Process.finishFirst(Reports.unread(host.reports), {}, host.brief.now(), 0, function(lane)
					return (lanes.moves.review:gsub("{lane}", lane))
				end, function(lane)
					return (lanes.moves.finish:gsub("{lane}", lane))
				end)
			end,
		},
		{
			name = "Landings",
			read = function()
				return Brief.landings(lanes, host.brief, branches())
			end,
		},
		{
			name = "Lanes",
			read = function()
				return Brief.lanes(lanes, host.brief, branches())
			end,
		},
		{
			name = "Owner",
			read = function()
				return Process.ownerWaits(host.read("OWNER.md"))
			end,
		},
	}
	local mode = host.mode
	if mode then
		table.insert(sources, 1, {
			name = "Dispatch",
			read = function(): { Brief.Item }
				return { { text = "mode " .. mode() } }
			end,
		})
	end
	if inbox then
		table.insert(sources, {
			name = "Supervisor",
			read = function()
				local items: { Brief.Item } = {}
				for line in host.read(inbox):gmatch("[^\r\n]+") do
					if line:match("%S") then
						table.insert(
							items,
							{ text = "message: " .. line, move = "review against STATE.md and current grants" }
						)
					end
				end
				return items
			end,
		})
	end
	table.insert(sources, {
		name = "Acceptance",
		read = function()
			return acceptance(host.read)
		end,
	})
	local features = host.features
	if features then
		table.insert(sources, {
			name = "Features",
			read = function(): { Brief.Item }
				local map = features()
				local items: { Brief.Item } = { { text = Checklist.featureLine("feature map", map) } }
				for _, finding in map.findings do
					table.insert(items, {
						text = ("%s:%d: %s"):format(finding.path, finding.line, finding.fact),
						move = "fix the feature map, then pass the product check",
						broken = true,
					})
				end
				return items
			end,
		})
	end
	return sources
end

return table.freeze(Seat)
