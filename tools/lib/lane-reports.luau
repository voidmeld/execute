--!strict
local Ops = require("./ops-util")
local fs = require("@std/fs")
local Files = require("./ops-files")
local Reports = {}
export type Store = {
	names: () -> { string },
	report: (string) -> string?,
	marker: (string) -> string?,
	record: (string, string) -> (),
	digest: (string) -> string,
}
function Reports.store(root: string): Store
	return {
		names = function()
			local names = {}
			local directory = root .. "/reports"
			if fs.exists(directory) then
				for _, entry in fs.listDirectory(directory) do
					local name = entry.name:match("^([%w][%w_%.%-]*)%.txt$")
					if entry.type == "file" and name and not name:match("%.%d+$") then
						table.insert(names, name)
					end
				end
			end
			return names
		end,
		report = function(name)
			return Files.readFile(root .. "/reports/" .. name .. ".txt")
		end,
		marker = function(name)
			return Files.readFile(root .. "/read/" .. name)
		end,
		record = function(name, digest)
			fs.createDirectory(root .. "/read", { makeParents = true })
			Files.writeFile(root .. "/read/" .. name, digest)
		end,
		digest = Files.sha256,
	}
end
function Reports.unread(store: Store): { string }
	local unread = {}
	for _, lane in store.names() do
		local report = store.report(lane)
		if report and report ~= "" and store.marker(lane) ~= store.digest(report) then
			table.insert(unread, lane)
		end
	end
	table.sort(unread)
	return unread
end
function Reports.acknowledge(store: Store, lane: string): string
	assert(lane:match(Ops.LANE_NAME), "invalid lane name")
	local report = store.report(lane)
	assert(report and report ~= "", "no report for " .. lane)
	store.record(lane, store.digest(report))
	return report
end

Reports.SUMMARY =
	"a summary block of at most 8 lines: a Verdict: line holding exactly one of the words ready, blocked or finding, then exactly one each of the Commits:, Checks: (with exit codes), Frames:, Unproven: and Next: lines"
function Reports.lastMessagePath(report: string): string
	return report:gsub("%.txt$", "") .. ".last-message"
end
local KEYS = { "Verdict", "Commits", "Checks", "Frames", "Unproven", "Next" }
function Reports.summary(report: string): { string }
	local block: { string } = {}
	for line in (report .. "\n"):gmatch("([^\n]*)\n") do
		if #block == 8 then
			break
		end
		table.insert(block, (line:gsub("\r$", "")))
	end
	return block
end
function Reports.summaryProblem(report: string?): string?
	if not report or report == "" then
		return "no report: write one starting with " .. Reports.SUMMARY
	end
	local block = Reports.summary(report)
	local verdict = (block[1] or ""):match("^Verdict: (%a+)$")
	if verdict ~= "ready" and verdict ~= "blocked" and verdict ~= "finding" then
		return "the report must start with Verdict: ready|blocked|finding; see " .. Reports.SUMMARY
	end
	for _, key in KEYS do
		local count = 0
		for _, line in block do
			if line:match("^" .. key .. ":") then
				if not line:match("^" .. key .. ":%s*%S") then
					return "fill the " .. key .. ": line; see " .. Reports.SUMMARY
				end
				count += 1
			end
		end
		if count ~= 1 then
			return ("the first 8 lines of the report must hold one %s: line; see %s"):format(key, Reports.SUMMARY)
		end
	end
	return nil
end
return Reports
