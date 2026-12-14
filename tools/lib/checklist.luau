--!strict

export type Row = { id: string, status: string, scenario: string, unscripted: boolean }
export type Tally = { rows: number, counts: { [string]: number }, unscripted: number }

local Checklist = {}

Checklist.STATUSES = table.freeze({ "pass", "source-pass", "partial", "fail", "unmeasured" })

local function cells(line: string): { string }
	local out: { string } = {}
	for cell in string.gmatch(string.sub(line, 2), "([^|]*)|") do
		table.insert(out, (string.gsub(cell, "^%s*(.-)%s*$", "%1")))
	end
	return out
end

function Checklist.status(text: string): string
	local label = text:lower():gsub("^source pass", "source-pass"):match("^([%a%-]+)") or ""
	return if table.find(Checklist.STATUSES, label) then label else "other"
end

function Checklist.ledger(text: string): { Row }
	local rows: { Row } = {}
	local seen: { [string]: boolean } = {}
	local header, separator = false, false
	for line in text:gmatch("[^\r\n]+") do
		if not line:match("^%s*|") then
			assert(not header or not line:find("|", 1, true), "restore the leading pipe in " .. line)
			continue
		end
		local fields = cells((line:gsub("^%s+", "")))
		assert(#fields == 5 and line:match("|%s*$"), "expected five pipe-delimited cells in " .. line)
		local id, requirement, measure, scenario, value = table.unpack(fields)
		if not header then
			assert(
				table.concat(fields, "|") == "ID|Requirement|Measure|Scenario|Status",
				"restore the acceptance table header"
			)
			header = true
			continue
		elseif not separator then
			for _, field in fields do
				assert(field:match("^:?%-+:?$"), "restore the acceptance table separator")
			end
			separator = true
			continue
		end
		assert(id:match("^[%u%d]+%-%d+$") and not seen[id], "use a unique acceptance ID like P-01 in " .. line)
		seen[id] = true
		assert(requirement ~= "" and measure ~= "", id .. " needs a requirement and measure")
		local status = value:match("^([^:]+)") or ""
		assert(table.find(Checklist.STATUSES, status), id .. " needs one of " .. table.concat(Checklist.STATUSES, ", "))
		local unscripted = scenario == "" or scenario:lower():match("^new:") ~= nil
		if status == "pass" then
			local run, frames, clips = value:match("^pass:%s+live=(%S+)%s+frames=(%S+)%s+clips=(%S+)$")
			assert(not unscripted and scenario:match("^[%w][%w_%.%-]*$"), id .. " needs a live scenario identifier")
			assert(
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
		table.insert(rows, { id = id, status = status, scenario = scenario, unscripted = unscripted })
	end
	assert(#rows > 0, "restore at least one acceptance row")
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

return table.freeze(Checklist)
