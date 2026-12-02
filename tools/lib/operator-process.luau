--!strict
local Brief = require("./operator-brief")

export type Entry = { who: string, evidence: string }
export type Seat = { as: string, move: string }
export type Gate = { name: string, pattern: string, move: string }
export type Judge = {
	label: string,
	build: string,
	releases: { string },
	every: number,
	counted: string,
	move: string,
	after: (string, string) -> boolean,
	visible: (string, string) -> boolean,
}
export type Stamp = { year: number, month: number, day: number, hour: number, min: number }
export type Budget = {
	used: string,
	left: { string },
	staleAfter: number,
	window: number,
	time: (Stamp) -> number,
	read: string,
	over: string,
}
type Reading = { at: number, used: number, left: number }

export type Size = { what: string, lines: number, target: number, running: boolean, move: string }

local Process = {}

function Process.entry(bytes: string?, release: string): Entry?
	local found: Entry? = nil
	for line in (bytes or ""):gmatch("[^\n]+") do
		local named, who, evidence = line:match("^([^\t]+)\t([^\t]+)\t([^\t]+)$")
		assert(named and who and evidence, "invalid entry: " .. line)
		if named == release then
			found = { who = who, evidence = evidence }
		end
	end
	return found
end

function Process.recordEntry(bytes: string?, release: string, entry: Entry, size: number?): string
	assert(release:match("^%S+$"), "expected a release without spaces")
	assert(entry.who:match("^[^\t\n]+$"), "expected who entered, on one line without tabs")
	assert(entry.evidence:match("^%S+$"), "expected an evidence path without spaces")
	assert(size ~= nil and size > 0, "no evidence at " .. entry.evidence)
	return (bytes or "") .. ("%s\t%s\t%s\n"):format(release, entry.who, entry.evidence)
end

function Process.entered(entry: Entry?, release: string, seat: Seat): { Brief.Item }
	if entry then
		return { { text = ("entered as %s: %s, %s"):format(seat.as, entry.who, entry.evidence) } }
	end
	return { { text = ("nobody has entered %s as %s"):format(release, seat.as), move = seat.move, broken = true } }
end

function Process.gate(files: string, gate: Gate): { Brief.Item }
	for file in files:gmatch("[^\n]+") do
		if file:match(gate.pattern) then
			return { { text = gate.name .. ": " .. file } }
		end
	end
	return { { text = ("no %s runs before a release"):format(gate.name), move = gate.move, broken = true } }
end

function Process.lastRun(scoreboard: string): (string?, string?)
	local label: string?, build: string? = nil, nil
	for line in scoreboard:gmatch("[^\n]+") do
		local row = line:match("^| (%d+%-%d+%-%d+ run[^|]-) |")
		if row then
			label, build = row, row:match(" at (%S+)$")
		end
	end
	return label, build
end

function Process.judge(judge: Judge): { Brief.Item }
	assert(judge.every >= 1 and judge.every % 1 == 0, "expected a positive whole number of releases between judge runs")
	local seen: { [string]: boolean } = {}
	local count = 0
	local previous = judge.build
	for _, release in judge.releases do
		if seen[release] or not judge.after(judge.build, release) then
			continue
		end
		seen[release] = true
		if judge.visible(previous, release) then
			count += 1
		end
		previous = release
	end
	local text = ("%d %s since %s"):format(count, judge.counted, judge.label)
	if count < judge.every then
		return { { text = text } }
	end
	return { { text = "judge due: " .. text, move = judge.move } }
end

function Process.simplify(size: Size): { Brief.Item }
	local items: { Brief.Item } = { { text = ("%s: %d lines, target %d"):format(size.what, size.lines, size.target) } }
	if size.lines > size.target and not size.running then
		table.insert(items, { text = "no simplification lane is running", move = size.move, broken = true })
	end
	return items
end

local function readings(ledger: string, budget: Budget): { Reading }
	local rows: { Reading } = {}
	for line in ledger:gmatch("[^\n]+") do
		local year, month, day, hour, minute, rest = line:match("^%- (%d+)%-(%d+)%-(%d+) (%d+):(%d+)(.*)$")
		local used = if rest then rest:match(budget.used) else nil
		local left: string? = nil
		for _, pattern in budget.left do
			left = left or (if rest then rest:match(pattern) else nil)
		end
		local usedNumber, leftNumber = tonumber(used or ""), tonumber(left or "")
		if usedNumber and leftNumber then
			table.insert(rows, {
				at = budget.time({
					year = assert(tonumber(year)),
					month = assert(tonumber(month)),
					day = assert(tonumber(day)),
					hour = assert(tonumber(hour)),
					min = assert(tonumber(minute)),
				}),
				used = usedNumber,
				left = leftNumber,
			})
		end
	end
	table.sort(rows, function(a: Reading, b: Reading): boolean
		return a.at < b.at
	end)
	return rows
end

local function rate(value: number, hours: number): number
	return math.round(value / math.max(hours, 1) * 100) / 100
end

function Process.budget(ledger: string, now: number, budget: Budget): { Brief.Item }
	local rows = readings(ledger, budget)
	local last = rows[#rows]
	assert(last, "no budget line reads `- <date> <time> ... <used>% ... <hours> h to reset`")
	if now - last.at > budget.staleAfter then
		return {
			{
				text = ("budget not read for %d hours"):format((now - last.at) // 3600),
				move = budget.read,
				broken = true,
			},
		}
	end
	local base = last
	for _, row in rows do
		if last.at - row.at <= budget.window and row.left >= last.left and row.used <= last.used then
			base = row
			break
		end
	end
	local burn = rate(last.used - base.used, (last.at - base.at) / 3600)
	local allowed = rate(100 - last.used, last.left)
	local text = ("used %d%%, burning %.2f%%/h, allowed %.2f%%/h"):format(last.used, burn, allowed)
	if burn <= allowed then
		return { { text = text } }
	end
	return { { text = "over budget: " .. text, move = budget.over, broken = true } }
end

return Process
