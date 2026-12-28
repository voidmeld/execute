--!strict
local Checklist = require("./checklist")

export type Row = { path: string, line: number, cells: { [string]: string } }
export type Column = { name: string, check: ((cell: string, row: Row) -> string?)? }
export type Matrix = { columns: { Column }, title: string, ids: string, gap: ((row: Row) -> boolean)? }
export type Report = {
	rows: number,
	gaps: number,
	coverage: { [string]: { string } },
	unmapped: { string },
	findings: { Checklist.Finding },
}

local Features = {}

function Features.link(cell: string): (string?, string?)
	return cell:match("^%[([^%]]+)%]%(([^%)%s]+)%)$")
end

function Features.lowest(cell: string, order: { string }): (string?, string?)
	local lowest: number? = nil
	for part in cell:gmatch("[^/]+") do
		local grade = part:match("^%s*(.-)%s*$") or ""
		local rank = table.find(order, grade)
		if rank == nil then
			return nil, "unknown grade " .. grade
		end
		lowest = math.min(lowest or rank, rank)
	end
	return if lowest then order[lowest] else nil, if lowest then nil else "names no grade"
end

local function matches(cells: { string }, matrix: Matrix): boolean
	if #cells ~= #matrix.columns then
		return false
	end
	for index, column in matrix.columns do
		if cells[index] ~= column.name then
			return false
		end
	end
	return true
end

function Features.audit(files: { Checklist.File }, ids: { string }, matrix: Matrix): Report
	local report: Report = { rows = 0, gaps = 0, coverage = {}, unmapped = {}, findings = {} }
	local function find(path: string, line: number, fact: string)
		table.insert(report.findings, { path = path, line = line, fact = fact })
	end
	for _, id in ids do
		report.coverage[id] = {}
	end
	for _, file in files do
		local count, fenced, state = 0, false, "outside"
		for number, line in file.text:split("\n") do
			local text = line:match("^%s*(.-)%s*$") or ""
			if text:match("^```") or text:match("^~~~") then
				fenced = not fenced
			end
			if fenced or text:sub(1, 1) ~= "|" then
				state = "outside"
				continue
			end
			local cells, closed = Checklist.cells(text)
			if state == "outside" then
				state = if matches(cells, matrix) then "separator" else "other"
				continue
			elseif state == "separator" then
				state = "rows"
				if not table.concat(cells):match("^[:%-]+$") then
					find(file.path, number, "needs a separator below the feature header")
				end
				continue
			elseif state == "other" then
				continue
			end
			count += 1
			if #cells ~= #matrix.columns or not closed then
				find(file.path, number, ("needs %d columns"):format(#matrix.columns))
				continue
			end
			local row: Row = { path = file.path, line = number, cells = {} }
			for index, column in matrix.columns do
				row.cells[column.name] = cells[index]
			end
			local title = row.cells[matrix.title]
			for _, column in matrix.columns do
				local problem = if column.check then column.check(row.cells[column.name], row) else nil
				if problem then
					find(file.path, number, ("%s: %s: %s"):format(title, column.name, problem))
				end
			end
			for part in row.cells[matrix.ids]:gmatch("[^,]+") do
				local id = part:match("^%s*(.-)%s*$") or ""
				local mapped = report.coverage[id]
				if mapped then
					table.insert(mapped, ("%s:%d %s"):format(file.path, number, title))
				else
					find(file.path, number, ("%s cites unknown row %s"):format(title, id))
				end
			end
			if matrix.gap and matrix.gap(row) then
				report.gaps += 1
			end
		end
		report.rows += count
		if count == 0 then
			find(file.path, 1, "has no feature table")
		end
	end
	for _, id in ids do
		if #report.coverage[id] == 0 then
			table.insert(report.unmapped, id)
		end
	end
	return report
end

function Features.line(label: string, report: Report): string
	return ("%s: %d features, unmapped rows %d, gaps %d, findings %d"):format(
		label,
		report.rows,
		#report.unmapped,
		report.gaps,
		#report.findings
	)
end

return table.freeze(Features)
