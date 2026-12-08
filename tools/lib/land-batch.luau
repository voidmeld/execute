--!strict
export type Entry = { name: string, reason: string? }
export type Steps = {
	apply: (name: string, tip: string) -> string,
	check: (tip: string, lanes: { string }) -> (),
	publish: (tip: string, reason: string?) -> string?,
}
export type Outcome = { tip: string, landed: { string }, failed: { [string]: string }, held: string? }

return function(base: string, entries: { Entry }, steps: Steps): Outcome
	local failed: { [string]: string } = {}
	local reasonOf: { [string]: string } = {}
	for _, entry in entries do
		local reason = entry.reason
		if reason and reason ~= "" and not reasonOf[entry.name] then
			reasonOf[entry.name] = reason
		end
	end
	local published = base
	local landed: { string } = {}
	local held: string? = nil
	local function build(tip: string, names: { string }): (string, { string })
		local applied: { string } = {}
		for _, name in names do
			local ok, result = pcall(steps.apply, name, tip)
			if ok then
				tip = result
				table.insert(applied, name)
			else
				failed[name] = tostring(result)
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
				failed[name] = tostring(note)
			end
			return false
		end
		published = tip
		table.move(applied, 1, #applied, #landed + 1, landed)
		if note then
			held = note
		end
		return true
	end
	local function solve(from: string, names: { string }, prefix: { string }): (string, { string })
		local tip, applied = build(from, names)
		if #applied == 0 then
			return from, applied
		end
		local included = table.clone(prefix)
		table.move(applied, 1, #applied, #included + 1, included)
		local ok, problem = pcall(steps.check, tip, included)
		if ok then
			if publishVerified(tip, applied) then
				return tip, applied
			end
			return from, {}
		elseif #applied == 1 then
			failed[applied[1]] = tostring(problem)
			return from, {}
		end
		local middle = #applied // 2
		local head, kept = solve(from, table.move(applied, 1, middle, 1, {}), prefix)
		local accepted = table.clone(prefix)
		table.move(kept, 1, #kept, #accepted + 1, accepted)
		local last, rest = solve(head, table.move(applied, middle + 1, #applied, 1, {}), accepted)
		table.move(rest, 1, #rest, #kept + 1, kept)
		return last, kept
	end
	local names: { string } = {}
	local queued: { [string]: boolean } = {}
	for _, entry in entries do
		if not queued[entry.name] then
			queued[entry.name] = true
			table.insert(names, entry.name)
		end
	end
	solve(base, names, {})
	return { tip = published, landed = landed, failed = failed, held = held }
end
