--!strict
local Failure = require("./land-failure")

export type Entry = { name: string, reason: string? }
export type Decision = { name: string, tip: string?, note: string?, failure: string? }
export type Steps = {
	apply: (name: string, tip: string) -> string,
	check: (tip: string, lanes: { string }, from: string) -> (),
	publish: (tip: string, reason: string?) -> string?,
	suspects: ((problem: string, lanes: { string }) -> { string })?,
	decided: ((decision: Decision) -> ())?,
	progress: ((line: string) -> ())?,
}
export type Outcome = {
	tip: string,
	landed: { string },
	failed: { [string]: string },
	held: string?,
	tips: { [string]: string },
	notes: { [string]: string },
}

return function(base: string, entries: { Entry }, steps: Steps): Outcome
	local failed: { [string]: string } = {}
	local tips: { [string]: string } = {}
	local notes: { [string]: string } = {}
	local reasonOf: { [string]: string } = {}
	for _, entry in entries do
		local reason = entry.reason
		reasonOf[entry.name] = if reason ~= "" then reason else nil
	end
	local published = base
	local landed: { string } = {}
	local held: string? = nil
	local function progress(line: string)
		if steps.progress then
			steps.progress(line)
		end
	end
	local function decide(decision: Decision)
		if steps.decided then
			steps.decided(decision)
		end
	end
	local function fail(name: string, detail: string)
		failed[name] = detail
		decide({ name = name, failure = detail })
	end
	local function build(tip: string, names: { string }): (string, { string })
		local applied: { string } = {}
		for _, name in names do
			local ok, result = pcall(steps.apply, name, tip)
			if ok then
				tip = result
				table.insert(applied, name)
			else
				fail(name, tostring(result))
			end
		end
		return tip, applied
	end
	local function publishVerified(tip: string, applied: { string }): boolean
		local reasons: { string } = {}
		local seen: { [string]: boolean } = {}
		for _, name in applied do
			local reason = reasonOf[name]
			if reason and not seen[reason] then
				seen[reason] = true
				table.insert(reasons, reason)
			end
		end
		local ok, note = pcall(steps.publish, tip, if #reasons > 0 then table.concat(reasons, "; ") else nil)
		if not ok then
			for _, name in applied do
				fail(name, tostring(note))
			end
			return false
		end
		published = tip
		table.move(applied, 1, #applied, #landed + 1, landed)
		if note then
			held = note
		end
		for _, name in applied do
			tips[name] = tip
			if note then
				notes[name] = note
			end
			decide({ name = name, tip = tip, note = note })
		end
		return true
	end
	local function attribute(problem: string, applied: { string }): { string }
		local named = if steps.suspects then steps.suspects(problem, applied) else {}
		local suspects: { string } = {}
		for _, name in applied do
			if table.find(named, name) then
				table.insert(suspects, name)
			end
		end
		return suspects
	end
	local function solve(from: string, names: { string }): string
		local tip, applied = build(from, names)
		if #applied == 0 then
			return from
		end
		local ok, problem = pcall(steps.check, tip, applied, from)
		if ok then
			progress("check passed for " .. table.concat(applied, ", "))
			return if publishVerified(tip, applied) then tip else from
		elseif #applied == 1 then
			progress("check failed for " .. applied[1])
			fail(applied[1], tostring(problem))
			return from
		end
		local detail = tostring(problem)
		progress("check problem: " .. Failure.brief(detail))
		local suspects = attribute(detail, applied)
		if #suspects > 0 and #suspects < #applied then
			local rest: { string } = {}
			for _, name in applied do
				if not table.find(suspects, name) then
					table.insert(rest, name)
				end
			end
			progress(
				("check failed for %s; suspects %s are checked alone before %s"):format(
					table.concat(applied, ", "),
					table.concat(suspects, ", "),
					table.concat(rest, ", ")
				)
			)
			return solve(solve(from, suspects), rest)
		end
		local middle = #applied // 2
		local head = table.move(applied, 1, middle, 1, {})
		local tail = table.move(applied, middle + 1, #applied, 1, {})
		progress(
			("check failed for %s; no lane is attributed, so bisecting %s then %s"):format(
				table.concat(applied, ", "),
				table.concat(head, ", "),
				table.concat(tail, ", ")
			)
		)
		return solve(solve(from, head), tail)
	end
	local names: { string } = {}
	local queued: { [string]: boolean } = {}
	for _, entry in entries do
		if not queued[entry.name] then
			queued[entry.name] = true
			table.insert(names, entry.name)
		end
	end
	solve(base, names)
	return { tip = published, landed = landed, failed = failed, held = held, tips = tips, notes = notes }
end
