--!strict

export type Row = { id: string, status: string, scenario: string, unscripted: boolean, file: string?, line: number? }
export type Tally = { rows: number, counts: { [string]: number }, unscripted: number }
export type File = { path: string, text: string }
export type Index = { path: string, text: string, read: (path: string) -> string? }
export type FeatureColumns = { id: string, acceptance: string, check: string, paths: { string } }
export type Finding = { path: string, line: number, fact: string }
export type FeatureMap = { features: number, unscripted: number, findings: { Finding } }

local Checklist = {}

Checklist.STATUSES = table.freeze({ "pass", "source-pass", "partial", "fail", "unmeasured" })
Checklist.FEATURE_COLUMNS = table.freeze({
	id = "[%u%d]+%-%d+",
	acceptance = "Acceptance rows",
	check = "Covering check",
	paths = table.freeze({ "Main source" }),
})

local function cells(line: string): { string }
	local out: { string } = {}
	for cell in string.gmatch(string.sub(line, 2), "([^|]*)|") do
		table.insert(out, (string.gsub(cell, "^%s*(.-)%s*$", "%1")))
	end
	return out
end

local function lines(text: string): { string }
	local out: { string } = {}
	for line in (text .. "\n"):gmatch("([^\n]*)\n") do
		table.insert(out, (line:gsub("\r$", "")))
	end
	return out
end

local function resolve(from: string, destination: string): string?
	local target = destination:gsub("^%s*<([^>]+)>%s*$", "%1"):match("^%s*([^%s#]+)") or ""
	if target == "" or target:match("^%a[%w+.-]*:") or target:sub(1, 2) == "//" then
		return nil
	end
	local parts: { string } = {}
	local base = if target:sub(1, 1) == "/" then "" else from:match("^(.*)/[^/]*$") or ""
	for part in (base .. "/" .. target):gmatch("[^/]+") do
		if part == ".." and #parts > 0 and parts[#parts] ~= ".." then
			table.remove(parts)
		elseif part ~= "." then
			table.insert(parts, part)
		end
	end
	return table.concat(parts, "/")
end

local function inside(path: string): boolean
	return path:sub(1, 2) ~= ".."
end

function Checklist.status(text: string): string
	local label = text:lower():gsub("^source pass", "source-pass"):match("^([%a%-]+)") or ""
	return if table.find(Checklist.STATUSES, label) then label else "other"
end

function Checklist.files(entry: File, read: ((path: string) -> string?)?): { File }
	if not read or ("\n" .. entry.text):find("\n%s*|") then
		return { entry }
	end
	local files: { File } = {}
	for number, line in lines(entry.text) do
		for destination in line:gmatch("%b[]%(([^%)]*)%)") do
			local path = resolve(entry.path, destination)
			local text = if path and inside(path) then read(path) else nil
			if path and not (text and ("\n" .. text):find("\n%s*|")) then
				local fact = if text then "has no ledger table" else "does not resolve"
				error(("%s:%d: links to %s, which %s"):format(entry.path, number, destination, fact), 0)
			elseif path and text then
				table.insert(files, { path = path, text = text })
			end
		end
	end
	return if #files > 0 then files else { entry }
end

function Checklist.ledger(source: string | Index): { Row }
	local rows: { Row } = {}
	local seen: { [string]: string } = {}
	local entry: File = if type(source) == "string"
		then { path = "ACCEPTANCE.md", text = source }
		else { path = source.path, text = source.text }
	for _, file in Checklist.files(entry, if type(source) == "string" then nil else source.read) do
		local header, separator = false, false
		for number, line in lines(file.text) do
			local function need(met: unknown, fact: string)
				if not met then
					error(("%s:%d: %s"):format(file.path, number, fact), 0)
				end
			end
			if not line:match("^%s*|") then
				need(not header or not line:find("|", 1, true), "restore the leading pipe in " .. line)
				continue
			end
			local fields = cells((line:gsub("^%s+", "")))
			need(#fields == 5 and line:match("|%s*$"), "expected five pipe-delimited cells in " .. line)
			local id, requirement, measure, scenario, value = table.unpack(fields)
			if not header then
				need(
					table.concat(fields, "|") == "ID|Requirement|Measure|Scenario|Status",
					"restore the acceptance table header"
				)
				header = true
				continue
			elseif not separator then
				for _, field in fields do
					need(field:match("^:?%-+:?$"), "restore the acceptance table separator")
				end
				separator = true
				continue
			end
			need(id:match("^[%u%d]+%-%d+$"), "use a unique acceptance ID like P-01 in " .. line)
			need(not seen[id], id .. " repeats " .. (seen[id] or id))
			seen[id] = ("%s:%d"):format(file.path, number)
			need(requirement ~= "" and measure ~= "", id .. " needs a requirement and measure")
			local status = value:match("^([^:]+)") or ""
			need(
				table.find(Checklist.STATUSES, status),
				id .. " needs one of " .. table.concat(Checklist.STATUSES, ", ")
			)
			local unscripted = scenario == "" or scenario:lower():match("^new:") ~= nil
			if status == "pass" then
				local run, frames, clips = value:match("^pass:%s+live=(%S+)%s+frames=(%S+)%s+clips=(%S+)$")
				need(not unscripted and scenario:match("^[%w][%w_%.%-]*$"), id .. " needs a live scenario identifier")
				need(
					run
						and frames
						and clips
						and frames ~= clips
						and run:match("%w")
						and frames:match("%w")
						and clips:match("%w"),
					id
						.. " needs live run, checkpoint frame and motion clip references. Follow ACCEPTANCE.md or lower the status"
				)
			end
			table.insert(rows, {
				id = id,
				status = status,
				scenario = scenario,
				unscripted = unscripted,
				file = file.path,
				line = number,
			})
		end
	end
	if #rows == 0 then
		error(entry.path .. ":1: restore at least one acceptance row", 0)
	end
	return rows
end

function Checklist.rows(text: string, idPattern: string): { Row }
	local out: { Row } = {}
	for line in string.gmatch(text, "[^\r\n]+") do
		if string.sub(line, 1, 1) == "|" then
			local row = cells(line)
			if #row >= 3 and string.match(row[1], "^" .. idPattern .. "$") then
				local scenario = row[#row - 1]
				table.insert(out, {
					id = row[1],
					status = Checklist.status(row[#row]),
					scenario = scenario,
					unscripted = scenario == "" or string.find(scenario, "new:", 1, true) ~= nil,
				})
			end
		end
	end
	return out
end

function Checklist.tally(rows: { Row }): Tally
	local counts: { [string]: number } = {}
	local unscripted = 0
	for _, row in rows do
		counts[row.status] = (counts[row.status] or 0) + 1
		if row.unscripted then
			unscripted += 1
		end
	end
	return { rows = #rows, counts = counts, unscripted = unscripted }
end

function Checklist.line(label: string, tally: Tally): string
	local parts: { string } = {}
	for _, status in Checklist.STATUSES do
		table.insert(parts, ("%s %d"):format(status, tally.counts[status] or 0))
	end
	if (tally.counts.other or 0) > 0 then
		table.insert(parts, ("other %d"):format(tally.counts.other))
	end
	return ("%s: %d rows, %s, without scenario %d"):format(
		label,
		tally.rows,
		table.concat(parts, ", "),
		tally.unscripted
	)
end

function Checklist.lines(label: string, rows: { Row }): { string }
	local order: { string } = {}
	local byFile: { [string]: { Row } } = {}
	for _, row in rows do
		local file = row.file or label
		if not byFile[file] then
			byFile[file] = {}
			table.insert(order, file)
		end
		table.insert(byFile[file], row)
	end
	local out: { string } = {}
	if #order > 1 or (order[1] or label) ~= label then
		for _, file in order do
			table.insert(out, Checklist.line(file, Checklist.tally(byFile[file])))
		end
	end
	table.insert(out, Checklist.line(label, Checklist.tally(rows)))
	return out
end

local function unnamed(cell: string): boolean
	local value = cell:lower()
	return value == "" or value == "none" or value:match("^new:") ~= nil or cell:match("^%[[^%]]*%]$") ~= nil
end

local function tables(file: File, visit: (number, string, { string }, { [string]: number }) -> ())
	local header: { [string]: number }? = nil
	local fenced = false
	for number, line in lines(file.text) do
		if line:match("^%s*```") or line:match("^%s*~~~") then
			fenced = not fenced
		end
		if fenced or not line:match("^%s*|") then
			header = nil
			continue
		end
		local fields = cells((line:gsub("^%s+", "")))
		if not header then
			local found: { [string]: number } = {}
			for index, field in fields do
				found[field:lower()] = index
			end
			header = found
		elseif not table.concat(fields):match("^[:%-]+$") then
			visit(number, line, fields, header)
		end
	end
end

function Checklist.featureMap(
	ledgers: { File },
	files: { File },
	exists: (path: string) -> boolean,
	columns: FeatureColumns?
): FeatureMap
	local names = columns or Checklist.FEATURE_COLUMNS
	local map: FeatureMap = { features = 0, unscripted = 0, findings = {} }
	local defined: { [string]: Finding } = {}
	local order: { string } = {}
	for _, ledger in ledgers do
		tables(ledger, function(number, _, fields)
			local id = fields[1]
			if id and id:match("^" .. names.id .. "$") and not defined[id] then
				defined[id] = { path = ledger.path, line = number, fact = id .. " appears in no feature row" }
				table.insert(order, id)
			end
		end)
	end
	if #order == 0 then
		local path = if ledgers[1] then ledgers[1].path else "ledger"
		table.insert(map.findings, { path = path, line = 1, fact = "no row ID matches " .. names.id })
	end
	local cited: { [string]: boolean } = {}
	for _, file in files do
		tables(file, function(number, line, fields, header)
			local acceptance = header[names.acceptance:lower()]
			if not acceptance then
				return
			end
			local function report(fact: string)
				table.insert(map.findings, { path = file.path, line = number, fact = fact })
			end
			map.features += 1
			local cell = (fields[acceptance] or ""):gsub("%]%b()", "]")
			for id in cell:gmatch("%f[%w]" .. names.id .. "%f[^%w%-]") do
				if defined[id] then
					cited[id] = true
				else
					report(("cites %s, which the ledger does not define"):format(id))
				end
			end
			local check = header[names.check:lower()]
			if unnamed(if check then fields[check] or "" else "") then
				map.unscripted += 1
			end
			for destination in line:gmatch("%b[]%(([^%)]*)%)") do
				local path = resolve(file.path, destination)
				if path and not (inside(path) and exists(path)) then
					report(("links to %s, which does not resolve"):format(destination))
				end
			end
			for _, name in names.paths do
				local listed = (fields[header[name:lower()] or 0] or ""):gsub("%b[]%b()", ""):gsub("<br%s*/?>", ",")
				for entry in listed:gmatch("[^,]+") do
					local path = entry:match("^%s*`?(.-)`?%s*$") or ""
					if not unnamed(path) and not (inside(path) and exists((path:gsub("[:#].*$", "")))) then
						report(("%s names %s, which does not exist"):format(name, path))
					end
				end
			end
		end)
	end
	for _, id in order do
		if not cited[id] then
			table.insert(map.findings, defined[id])
		end
	end
	return map
end

function Checklist.featureLine(label: string, map: FeatureMap): string
	return ("%s: %d features, without scenario %d, findings %d"):format(
		label,
		map.features,
		map.unscripted,
		#map.findings
	)
end

return table.freeze(Checklist)
