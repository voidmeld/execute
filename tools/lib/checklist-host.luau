--!strict

local Checklist = require("./checklist")
local fs = require("@std/fs")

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

return table.freeze(Host)
