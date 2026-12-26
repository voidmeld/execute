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

export type Unlanded = { lane: string, finishedAt: number }
export type Layer = { name: string, rank: number, finding: string }
export type Release = { day: string, reason: string? }

function Process.finishFirst(
	unread: { string },
	unlanded: { Unlanded },
	now: number,
	maxAge: number,
	review: (string) -> string,
	finish: (string) -> string
): { Brief.Item }
	assert(maxAge >= 0, "expected a nonnegative age")
	local items: { Brief.Item } = {}
	for _, lane in unread do
		table.insert(items, {
			text = "unread report: " .. lane,
			broken = true,
			move = review(lane),
			kind = "unread report",
			lane = lane,
		})
	end
	for _, work in unlanded do
		if now - work.finishedAt > maxAge then
			table.insert(items, {
				text = "finished work awaits landing: " .. work.lane,
				broken = true,
				move = finish(work.lane),
				kind = "finished work awaits landing",
				lane = work.lane,
			})
		end
	end
	return items
end

function Process.requireFinished(blockers: { Brief.Item })
	local first = blockers[1]
	assert(not first, if first then "cannot start new work: " .. first.text else "")
end

local function share(count: number, total: number, target: number, label: string, move: string): Brief.Item
	assert(target >= 0 and target <= 1, "expected a share between zero and one")
	local short = total > 0 and count / total < target
	return {
		text = ("%d of %d %s (target %g%%)"):format(count, total, label, target * 100),
		broken = short or nil,
		move = if short then move else nil,
	}
end

function Process.mission(rows: { { Layer } }, runningLayers: { string }, target: number, move: string): { Brief.Item }
	local lowest: Layer? = nil
	for _, layer in rows[#rows] or {} do
		if not lowest or layer.rank < lowest.rank then
			lowest = layer
		end
	end
	if not lowest then
		return { { text = "latest scoreboard row has no graded layer", broken = true, move = move } }
	end
	local count = 0
	for _, name in runningLayers do
		if name == lowest.name then
			count += 1
		end
	end
	return {
		{ text = lowest.name .. ": " .. lowest.finding },
		share(count, #runningLayers, target, "running lanes name " .. lowest.name, move),
	}
end

function Process.releaseShare(
	releases: { Release },
	day: string,
	visible: (string) -> boolean,
	target: number,
	move: string
): { Brief.Item }
	local count, total = 0, 0
	for _, release in releases do
		if release.day == day then
			total += 1
			if release.reason and release.reason ~= "" and visible(release.reason) then
				count += 1
			end
		end
	end
	return { share(count, total, target, "releases were user-visible on " .. day, move) }
end

export type Blocker = { id: string, summary: string, since: number, ownerAction: string? }

function Process.ownerWaits(checklist: string): { Brief.Item }
	local items: { Brief.Item } = {}
	for line in checklist:gmatch("[^\r\n]+") do
		local open = line:match("^%- %[ %] (.+)$")
		if open then
			table.insert(items, { text = open })
		end
	end
	if #items == 0 then
		table.insert(items, { text = "nothing waits on the owner" })
	end
	return items
end

local function formatAge(seconds: number): string
	if seconds < 3600 then
		return ("%dm"):format(math.floor(seconds / 60))
	end
	return ("%.1fh"):format(seconds / 3600)
end

function Process.escalate(blockers: { Blocker }, now: number, afterSeconds: number, move: string): { Brief.Item }
	assert(afterSeconds >= 0, "expected a nonnegative escalation age")
	local items: { Brief.Item } = {}
	for _, blocker in blockers do
		local age = now - blocker.since
		if age >= afterSeconds then
			table.insert(items, {
				text = ("blocker overdue (%s): %s - %s"):format(formatAge(age), blocker.id, blocker.summary),
				broken = true,
				move = blocker.ownerAction or move,
				kind = "blocker overdue",
				lane = blocker.id,
			})
		end
	end
	return items
end

return Process
