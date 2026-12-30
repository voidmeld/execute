--!strict
local BranchAge = {}
export type Limits = { limit: number, warn: number? }
export type Refs = { trunk: string, remote: string }
export type Entry = { name: string, createdAt: number }
export type Checkout = { path: string, behind: number }
export type Item = { text: string, move: string?, broken: boolean?, kind: string? }
export type Run = (argv: { string }) -> string
local function lastLine(text: string): string?
	local last = #text
	while last > 0 and text:byte(last) == 10 do
		last -= 1
	end
	local i = last
	while i > 0 and text:byte(i) ~= 10 do
		i -= 1
	end
	return if last > 0 then text:sub(i + 1, last) else nil
end
local function span(seconds: number): string
	return ("%g h"):format(seconds / 3600)
end
local function hours(seconds: number): string
	return ("%.1f h"):format(seconds / 3600)
end
local function commitTime(run: Run, argv: { string }): number?
	return tonumber(run(argv):match("%d+") or "")
end
local function oldestAhead(run: Run, base: string, ref: string): number?
	local last = lastLine(run({ "git", "log", "--format=%ct", base .. ".." .. ref }))
	return if last ~= nil then tonumber(last) else nil
end
function BranchAge.created(run: Run, refs: Refs, name: string): number?
	local oldest = lastLine(run({ "git", "reflog", "show", "--date=unix", "--format=%gd", "refs/heads/" .. name }))
	local stamp = if oldest ~= nil then oldest:match("@{(%d+)}$") else nil
	return (if stamp ~= nil then tonumber(stamp) else nil)
		or oldestAhead(run, refs.remote .. "/" .. refs.trunk, name)
		or commitTime(run, { "git", "log", "-1", "--format=%ct", name })
end
function BranchAge.read(run: Run, refs: Refs): { Entry }
	local base = refs.remote .. "/" .. refs.trunk
	local entries: { Entry } = {}
	for name in run({ "git", "for-each-ref", "--format=%(refname:short)", "refs/heads" }):gmatch("[^\n]+") do
		if name ~= refs.trunk then
			table.insert(entries, { name = name, createdAt = BranchAge.created(run, refs, name) or 0 })
		end
	end
	local remotes = run({ "git", "for-each-ref", "--format=%(refname:short)", "refs/remotes/" .. refs.remote })
	for name in remotes:gmatch("[^\n]+") do
		if name ~= base and name ~= refs.remote .. "/HEAD" and name ~= refs.remote then
			local created = oldestAhead(run, base, name)
				or commitTime(run, { "git", "log", "-1", "--format=%ct", name })
			table.insert(entries, { name = name, createdAt = created or 0 })
		end
	end
	return entries
end
function BranchAge.checkouts(run: Run, refs: Refs): { Checkout }
	local found: { Checkout } = {}
	local trunkTime = commitTime(run, { "git", "log", "-1", "--format=%ct", refs.remote .. "/" .. refs.trunk })
	if trunkTime == nil then
		return found
	end
	local path: string? = nil
	for line in run({ "git", "worktree", "list", "--porcelain" }):gmatch("[^\n]+") do
		local at = line:match("^worktree (.+)$")
		if at then
			path = at
		elseif line == "detached" and path ~= nil then
			local headTime = commitTime(run, { "git", "-C", path, "log", "-1", "--format=%ct", "HEAD" })
			if headTime ~= nil then
				table.insert(found, { path = path, behind = math.max(0, trunkTime - headTime) })
			end
		end
	end
	return found
end
function BranchAge.items(entries: { Entry }, now: number, limits: Limits): { Item }
	local items: { Item } = {}
	for _, entry in entries do
		local age = now - entry.createdAt
		local text = ("branch %s is %s old"):format(entry.name, hours(age))
		if age >= limits.limit then
			table.insert(items, {
				text = ("%s, past the %s limit"):format(text, span(limits.limit)),
				broken = true,
				kind = "stale branch",
				move = "merge it to the trunk or delete it unmerged now",
			})
		elseif limits.warn and age >= limits.warn then
			table.insert(items, {
				text = text,
				kind = "aging branch",
				move = ("land it or delete it before it reaches %s"):format(span(limits.limit)),
			})
		else
			table.insert(items, { text = text })
		end
	end
	return items
end
function BranchAge.checkoutItems(checkouts: { Checkout }, limits: Limits): { Item }
	local items: { Item } = {}
	for _, checkout in checkouts do
		local text = ("checkout %s is %s behind the trunk"):format(checkout.path, hours(checkout.behind))
		if checkout.behind >= limits.limit then
			table.insert(
				items,
				{ text = text, broken = true, kind = "stale checkout", move = "sync it to the trunk or delete it" }
			)
		else
			table.insert(items, { text = text })
		end
	end
	return items
end
function BranchAge.stale(entries: { Entry }, now: number, limits: Limits): { string }
	local names: { string } = {}
	for _, entry in entries do
		if now - entry.createdAt >= limits.limit then
			table.insert(names, entry.name)
		end
	end
	return names
end
return BranchAge
