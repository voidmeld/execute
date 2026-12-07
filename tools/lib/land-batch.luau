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
	local function solve(from: string, names: { string }, prefix: { string }): (string, { string })
		local tip, applied = build(from, names)
		if #applied == 0 then
			return from, applied
		end
		local included = table.clone(prefix)
		table.move(applied, 1, #applied, #included + 1, included)
		local ok, problem = pcall(steps.check, tip, included)
		if ok then
			return tip, applied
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
	local tip, landed = solve(base, names, {})
	if #landed == 0 then
		return { tip = base, landed = landed, failed = failed }
	end
	local included: { [string]: boolean } = {}
	for _, name in landed do
		included[name] = true
	end
	local reasons: { string } = {}
	local seen: { [string]: boolean } = {}
	for _, entry in entries do
		local reason = entry.reason
		if reason and reason ~= "" and included[entry.name] and not seen[reason] then
			seen[reason] = true
			table.insert(reasons, reason)
		end
	end
	local ok, held = pcall(steps.publish, tip, if #reasons > 0 then table.concat(reasons, "; ") else nil)
	if not ok then
		for _, name in landed do
			failed[name] = tostring(held)
		end
		return { tip = base, landed = {}, failed = failed }
	end
	return { tip = tip, landed = landed, failed = failed, held = held }
end
