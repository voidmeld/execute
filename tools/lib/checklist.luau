--!strict

export type Row = {
	id: string,
	status: string,
	scenario: string,
	unscripted: boolean,
	file: string?,
	line: number?,
	mixed: boolean?,
}
export type Tally = { rows: number, counts: { [string]: number }, unscripted: number }
export type File = { path: string, text: string }
export type Index = { path: string, text: string, read: (path: string) -> string? }
export type FeatureColumns = { id: string, acceptance: string, check: string, paths: { string } }
export type Finding = { path: string, line: number, fact: string }
export type FeatureMap = { features: number, unscripted: number, findings: { Finding } }
export type Evaluator = { path: string, line: number, runner: string? }
export type Known = { [string]: Evaluator }
export type Registration = {
	files: string,
	calls: { string }?,
	names: ((file: File) -> { string })?,
	runner: string?,
	reached: ((path: string) -> boolean)?,
}
export type Pins = { rows: number, unpinned: number, baseline: number, findings: { Finding } }

local Checklist = {}

Checklist.STATUSES = table.freeze({ "pass", "source-pass", "partial", "fail", "unmeasured" })
local STATUS_SET: { [string]: boolean } = {}
for _, status in Checklist.STATUSES do
	STATUS_SET[status] = true
end
local MIXED_WORDS =
	table.freeze({ "fail", "failed", "failing", "fails", "partial", "unmeasured", "unproven", "unproved", "blocked" })
Checklist.FEATURE_COLUMNS = table.freeze({
	id = "[%u%d]+%-%d+",
	acceptance = "Acceptance rows",
	check = "Covering check",
	paths = table.freeze({ "Main source" }),
})

local function cells(line: string): ({ string }, boolean)
	local out: { string } = {}
	local start = 2
	local escaped = false
	for index = 2, #line do
		local char = line:sub(index, index)
		if char == "|" and not escaped then
			local cell = line:sub(start, index - 1)
			table.insert(out, (cell:gsub("^%s*(.-)%s*$", "%1")))
			start = index + 1
		end
		escaped = char == "\\" and not escaped
	end
	return out, line:find("%S", start) == nil
end

Checklist.cells = cells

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
	return if STATUS_SET[label] then label else "other"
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
			local fields, closed = cells((line:gsub("^%s+", "")))
			need(#fields == 5 and closed, "expected five pipe-delimited cells in " .. line)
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
			need(STATUS_SET[status], id .. " needs one of " .. table.concat(Checklist.STATUSES, ", "))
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

local CLAIMS: { [string]: boolean } = { pass = true, passed = true, passes = true, passing = true }

local function mixed(cell: string, status: string): boolean
	if status ~= "pass" then
		local word = cell:lower():gsub("^%W*%[[ x]%]", ""):match("%w+")
		return status == "other" and (if word then CLAIMS[word] == true else cell:find("✅", 1, true) ~= nil)
	end
	local value = " " .. cell:lower():gsub("[^%w]+", " ") .. " "
	value = value:gsub(" 0 fail%a*", " "):gsub(" no fail%a*", " ")
	for _, word in MIXED_WORDS do
		if value:find(" " .. word .. " ", 1, true) then
			return true
		end
	end
	return false
end

function Checklist.rows(text: string, idPattern: string, path: string?): { Row }
	local out: { Row } = {}
	local whole = "^" .. idPattern .. "$"
	for number, line in lines(text) do
		if string.sub(line, 1, 1) == "|" then
			local row = cells(line)
			if #row >= 3 and string.match(row[1], whole) then
				local scenario = row[#row - 1]
				local status = Checklist.status(row[#row])
				table.insert(out, {
					id = row[1],
					status = status,
					scenario = scenario,
					unscripted = scenario == "" or string.find(scenario, "new:", 1, true) ~= nil,
					file = path,
					line = if path then number else nil,
					mixed = if mixed(row[#row], status) then true else nil,
				})
			end
		end
	end
	return out
end

function Checklist.citations(cell: string): ({ string }, boolean)
	local marker = cell:lower():find("new:", 1, true)
	local built = if marker then cell:sub(1, marker - 1) else cell
	local names: { string } = {}
	for name in built:gmatch("`([^`]+)`") do
		table.insert(names, name)
	end
	if #names == 0 then
		for part in built:gmatch("[^,;]+") do
			local name = part:match("^%s*([%w][%w_%.%-/]*)%s*$")
			if name and name:lower() ~= "none" then
				table.insert(names, name)
			end
		end
	end
	return names, marker ~= nil
end

local function literal(argument: string?): string?
	local text = (argument or ""):match("^%s*(.-)%s*$") or ""
	return text:match('^"([^"\\]*)"$') or text:match("^'([^'\\]*)'$")
end

function Checklist.evaluators(files: { File }, registrations: { Registration }): Known
	local known: Known = {}
	for _, registration in registrations do
		local function add(file: File, name: string, line: number)
			local runner = registration.runner
			if registration.reached and not registration.reached(file.path) then
				runner = nil
			end
			local current = known[name]
			if not current or (runner and not current.runner) then
				known[name] = { path = file.path, line = line, runner = runner }
			end
		end
		for _, file in files do
			local captured = file.path:match(registration.files)
			if not captured then
				continue
			end
			local calls = registration.calls
			if calls and #calls > 0 then
				local CallScanner = require("../../extensions/luau/call-scanner")
				for _, call in calls do
					for _, found in CallScanner.findCalls(file.text, call) do
						local name = literal(found.args[1])
						if name then
							add(file, name, CallScanner.lineOf(file.text, found.start))
						end
					end
				end
			end
			if registration.names then
				for _, name in registration.names(file) do
					add(file, name, 1)
				end
			elseif not registration.calls then
				add(file, captured, 1)
			end
		end
	end
	return known
end

function Checklist.pins(rows: { Row }, known: Known, baseline: number): Pins
	assert(baseline >= 0 and baseline % 1 == 0, "expected a nonnegative whole number of unpinned rows")
	local findings: { Finding } = {}
	local open: { string } = {}
	local unpinned = 0
	for _, row in rows do
		local names, unbuilt = Checklist.citations(row.scenario)
		local problem: string? = if #names == 0 then "names no scenario or check" else nil
		for _, name in names do
			local evaluator = known[name]
			if not evaluator then
				problem = ("cites %s, which nothing evaluates"):format(name)
				break
			elseif not evaluator.runner then
				problem = ("cites %s, which %s:%d defines and nothing runs"):format(
					name,
					evaluator.path,
					evaluator.line
				)
				break
			end
		end
		local unread = row.status == "other" and row.mixed == true
		local passing = row.status == "pass" or unread
		if problem then
			unpinned += 1
			if not passing then
				table.insert(open, row.id)
			end
		end
		if unread then
			problem = "does not start its status with the word pass"
		elseif not problem and passing and unbuilt then
			problem = "still lists a new: scenario that is not built"
		elseif not problem and passing and row.mixed then
			problem = "has a passing status that also names a failure or a gap"
		end
		if passing and problem then
			table.insert(findings, {
				path = row.file or "ledger",
				line = row.line or 1,
				fact = ("%s passes but %s"):format(row.id, problem),
			})
		end
	end
	if unpinned > baseline then
		local first: Row? = rows[1]
		table.insert(findings, {
			path = if first and first.file then first.file else "ledger",
			line = 1,
			fact = ("%d rows cite nothing that runs, above the baseline %d%s"):format(
				unpinned,
				baseline,
				if #open > 0 then ": " .. table.concat(open, ", ") else ""
			),
		})
	end
	return { rows = #rows, unpinned = unpinned, baseline = baseline, findings = findings }
end

function Checklist.pinLine(label: string, pins: Pins): string
	return ("%s: %d of %d rows cite nothing that runs, baseline %d, findings %d"):format(
		label,
		pins.unpinned,
		pins.rows,
		pins.baseline,
		#pins.findings
	)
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
	local whole, cites = "^" .. names.id .. "$", "%f[%w]" .. names.id .. "%f[^%w%-]"
	for _, ledger in ledgers do
		tables(ledger, function(number, _, fields)
			local id = fields[1]
			if id and id:match(whole) and not defined[id] then
				defined[id] = { path = ledger.path, line = number, fact = id .. " appears in no feature row" }
				table.insert(order, id)
			end
		end)
	end
	if #order == 0 then
		local path = if ledgers[1] then ledgers[1].path else "ledger"
		table.insert(map.findings, { path = path, line = 1, fact = "no row ID matches " .. names.id })
	end
	local acceptanceKey = names.acceptance:lower()
	local checkKey = names.check:lower()
	local pathCols: { { name: string, key: string } } = {}
	for _, name in names.paths do
		table.insert(pathCols, { name = name, key = name:lower() })
	end
	local cited: { [string]: boolean } = {}
	for _, file in files do
		tables(file, function(number, line, fields, header)
			local acceptance = header[acceptanceKey]
			if not acceptance then
				return
			end
			local function report(fact: string)
				table.insert(map.findings, { path = file.path, line = number, fact = fact })
			end
			map.features += 1
			local cell = (fields[acceptance] or ""):gsub("%]%b()", "]")
			for id in cell:gmatch(cites) do
				if defined[id] then
					cited[id] = true
				else
					report(("cites %s, which the ledger does not define"):format(id))
				end
			end
			local check = header[checkKey]
			if unnamed(if check then fields[check] or "" else "") then
				map.unscripted += 1
			end
			for destination in line:gmatch("%b[]%(([^%)]*)%)") do
				local path = resolve(file.path, destination)
				if path and not (inside(path) and exists(path)) then
					report(("links to %s, which does not resolve"):format(destination))
				end
			end
			for _, column in pathCols do
				local listed = (fields[header[column.key] or 0] or ""):gsub("%b[]%b()", ""):gsub("<br%s*/?>", ",")
				for entry in listed:gmatch("[^,]+") do
					local path = entry:match("^%s*`?(.-)`?%s*$") or ""
					if not unnamed(path) and not (inside(path) and exists((path:gsub("[:#].*$", "")))) then
						report(("%s names %s, which does not exist"):format(column.name, path))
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
