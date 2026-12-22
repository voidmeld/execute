--!strict

local Command = require("./command-result")
local Checklist = require("./checklist")
local Files = require("./ops-files")
local fs = require("@std/fs")
local process = require("@std/process")

export type PinPolicy = {
	ledger: string,
	idPattern: string?,
	registrations: { Checklist.Registration },
	baseline: string,
}

local Host = {}

local function reader(root: string): (path: string) -> string?
	return function(path)
		local full = root .. "/" .. path
		return if fs.exists(full) and fs.type(full) == "file" then fs.readFileToString(full) else nil
	end
end

function Host.burndown(ledger: string, rerun: string): number
	local read = reader(".")
	local lines: { string } = {}
	local ok, problem = pcall(function()
		lines = Checklist.lines(ledger, Checklist.ledger({ path = ledger, text = read(ledger) or "", read = read }))
	end)
	if not ok then
		lines = { tostring(problem), "Fix the ledger, then rerun: " .. rerun }
	end
	for _, line in lines do
		print(line)
	end
	return if ok then 0 else 1
end

function Host.featureMap(
	root: string,
	ledger: string,
	paths: { string },
	columns: Checklist.FeatureColumns?
): Checklist.FeatureMap
	local read = reader(root)
	local missing: { Checklist.Finding } = {}
	local function file(path: string): Checklist.File
		local text = read(path)
		if not text then
			table.insert(missing, { path = path, line = 1, fact = "does not exist" })
		end
		return { path = path, text = text or "" }
	end
	local features: { Checklist.File } = {}
	for _, path in paths do
		if path:sub(-1) ~= "/" then
			table.insert(features, file(path))
		elseif fs.exists(root .. "/" .. path) then
			local names: { string } = {}
			for _, entry in fs.listDirectory(root .. "/" .. path) do
				if entry.type == "file" and entry.name:match("%.md$") then
					table.insert(names, entry.name)
				end
			end
			table.sort(names)
			for _, name in names do
				table.insert(features, file(path .. name))
			end
		end
	end
	local map = Checklist.featureMap(Checklist.files(file(ledger), read), features, function(path)
		return fs.exists(root .. "/" .. path)
	end, columns)
	table.move(map.findings, 1, #map.findings, #missing + 1, missing)
	map.findings = missing
	return map
end

function Host.features(ledger: string, paths: { string }, columns: Checklist.FeatureColumns?, rerun: string): number
	local lines: { string } = {}
	local findings = 1
	local ok, problem = pcall(function()
		local map = Host.featureMap(".", ledger, paths, columns)
		for _, finding in map.findings do
			table.insert(lines, ("%s:%d: %s"):format(finding.path, finding.line, finding.fact))
		end
		table.insert(lines, Checklist.featureLine("feature map", map))
		findings = #map.findings
	end)
	if not ok then
		table.insert(lines, tostring(problem))
	end
	if findings > 0 then
		table.insert(lines, "Fix each finding, then rerun: " .. rerun)
	end
	for _, line in lines do
		print(line)
	end
	return if findings > 0 then 1 else 0
end

function Host.evaluators(root: string, registrations: { Checklist.Registration }): Checklist.Known
	local listed = process.run(
		{ "git", "ls-files", "-z", "--cached", "--others", "--exclude-standard" },
		{ cwd = root }
	)
	assert(Command.passed(listed), "could not list files in " .. root .. ": " .. listed.stderr)
	local files: { Checklist.File } = {}
	for path in listed.stdout:gmatch("[^%z]+") do
		for _, registration in registrations do
			if path:match(registration.files) and fs.exists(root .. "/" .. path) then
				table.insert(files, { path = path, text = fs.readFileToString(root .. "/" .. path) })
				break
			end
		end
	end
	return Checklist.evaluators(files, registrations)
end

function Host.pins(root: string, policy: PinPolicy, write: boolean, rerun: string): number
	local lines: { string } = {}
	local ok, problem = pcall(function(): boolean
		local read = reader(root)
		local entry: Checklist.File = {
			path = policy.ledger,
			text = assert(read(policy.ledger), policy.ledger .. ":1: does not exist"),
		}
		local rows: { Checklist.Row } = {}
		if policy.idPattern then
			for _, file in Checklist.files(entry, read) do
				local found = Checklist.rows(file.text, policy.idPattern, file.path)
				table.move(found, 1, #found, #rows + 1, rows)
			end
			assert(#rows > 0, policy.ledger .. ":1: no row ID matches " .. policy.idPattern)
		else
			rows = Checklist.ledger({ path = entry.path, text = entry.text, read = read })
		end
		local recorded = read(policy.baseline)
		local baseline = tonumber((recorded or "0"):match("^%s*(%d+)%s*$") or "")
		assert(baseline, policy.baseline .. ":1: expected one whole number")
		local pins = Checklist.pins(rows, Host.evaluators(root, policy.registrations), baseline)
		for _, finding in pins.findings do
			table.insert(lines, ("%s:%d: %s"):format(finding.path, finding.line, finding.fact))
		end
		table.insert(lines, Checklist.pinLine("pins", pins))
		if #pins.findings == 0 and pins.unpinned < baseline then
			if write then
				Files.writeFile(root .. "/" .. policy.baseline, pins.unpinned .. "\n")
			end
			table.insert(
				lines,
				(if write then "Recorded %d in %s" else "Lower the baseline to %d in %s"):format(
					pins.unpinned,
					policy.baseline
				)
			)
		end
		return #pins.findings == 0
	end)
	if not ok then
		table.insert(lines, tostring(problem))
	end
	local passed = ok and problem == true
	if not passed then
		table.insert(lines, "Fix each finding, then rerun: " .. rerun)
	end
	for _, line in lines do
		print(line)
	end
	return if passed then 0 else 1
end

return table.freeze(Host)
