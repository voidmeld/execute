--!strict

export type Row = { id: string, status: string, scenario: string, unscripted: boolean }
export type Tally = { rows: number, counts: { [string]: number }, unscripted: number }

local Checklist = {}

Checklist.STATUSES = table.freeze({ "pass", "partial", "fail", "unmeasured" })

local function cells(line: string): { string }
	local out: { string } = {}
	for cell in string.gmatch(string.sub(line, 2), "([^|]*)|") do
		table.insert(out, (string.gsub(cell, "^%s*(.-)%s*$", "%1")))
	end
	return out
end

function Checklist.status(text: string): string
	local lowered = string.lower(text)
	for _, status in Checklist.STATUSES do
		if string.sub(lowered, 1, #status) == status then
			return status
		end
	end
	return "other"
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
