--!strict

export type Pins = { [string]: { source: string, rev: string } }
export type Change = { read name: string, read from: string, read to: string, read commit: string? }
export type Recorded = { read source: string, read rev: string, read commit: string, read follows: string? }
export type Audit = { rev: string, commit: string, behind: boolean, moved: boolean }

local function escape(text: string): string
	return (text:gsub("%p", "%%%0"))
end

local function version(tag: string): { number }?
	local major, minor, patch = tag:match("^v(%d+)%.(%d+)%.(%d+)$")
	if not major then
		return nil
	end
	return { tonumber(major) or 0, tonumber(minor) or 0, tonumber(patch) or 0 }
end

local function newer(left: { number }, right: { number }): boolean
	for index = 1, 3 do
		if left[index] ~= right[index] then
			return left[index] > right[index]
		end
	end
	return false
end

local function latest(listing: string): string?
	local best: string? = nil
	local bestVersion: { number }? = nil
	for tag in listing:gmatch("refs/tags/([^%s%^]+)") do
		local parsed = version(tag)
		if parsed and (bestVersion == nil or newer(parsed, bestVersion)) then
			best, bestVersion = tag, parsed
		end
	end
	return best
end

local function entries(text: string, visit: (name: string, start: number, body: string) -> ())
	local position = 1
	while true do
		local start, finish = text:find("[%a_][%w_]*%s*=%s*%b{}", position)
		if not start or not finish then
			return
		end
		local name = assert(text:match("^[%a_][%w_]*", start))
		local open = string.find(text, "{", start, true)
		if not open then
			return
		end
		local body = text:sub(open, finish)
		if body:find('source%s*=%s*"') and body:find('rev%s*=%s*"') and not body:sub(2):find("{", 1, true) then
			visit(name, open, body)
			position = finish + 1
		else
			position = open + 1
		end
	end
end

local function pins(manifest: string): Pins
	local found: Pins = {}
	entries(manifest, function(name, _, body)
		local source, rev = body:match('source%s*=%s*"([^"]*)"'), body:match('rev%s*=%s*"([^"]*)"')
		if source and rev then
			found[name] = { source = source, rev = rev }
		end
	end)
	return found
end

local function declares(manifest: string): Pins
	local block = manifest:match("[^%w_]dependencies%s*=%s*(%b{})")
	return if block then pins(block) else {}
end

local function repository(source: string): string
	return (source:gsub("/+$", ""):gsub("%.git$", ""))
end

local function commit(rev: string): boolean
	return #rev == 40 and rev:match("^%x+$") ~= nil
end

local function record(body: string, change: Change): (string, number)
	local prefix, recorded = body:match('([%s{,]commit%s*=%s*")([^"]*)"')
	if not prefix or not recorded then
		return body, 0
	end
	local target = change.commit or (if commit(change.to) then change.to else nil)
	if not target then
		error(
			("%s records the commit of %s, and %s did not resolve to one"):format(change.name, change.from, change.to),
			0
		)
	end
	return body:gsub(escape(prefix .. recorded), (prefix .. target):gsub("%%", "%%%%"), 1)
end

local function rewrite(text: string, change: Change, source: string?): (string, number)
	local count = 0
	local pieces: { string } = {}
	local cursor = 1
	entries(text, function(name, start, body)
		if name ~= change.name then
			return
		end
		local replaced, hits =
			body:gsub('(rev%s*=%s*")' .. escape(change.from) .. '"', "%1" .. change.to:gsub("%%", "%%%%") .. '"')
		if hits > 0 then
			local dated, records = record(replaced, change)
			table.insert(pieces, text:sub(cursor, start - 1))
			table.insert(pieces, dated)
			cursor = start + #body
			count += hits + records
		end
	end)
	table.insert(pieces, text:sub(cursor))
	local result = table.concat(pieces)
	local function swap(pattern: string, replacement: string)
		local hits
		result, hits = result:gsub(pattern, (replacement:gsub("%%", "%%%%")))
		count += hits
	end
	local mount = change.name .. "@" .. change.from
	local kept: { string } = {}
	local from = 1
	while true do
		local start, finish = result:find(mount, from, true)
		if not start or not finish then
			break
		end
		table.insert(kept, result:sub(from, start - 1))
		local before = if start > 1 then result:sub(start - 1, start - 1) else ""
		if before:match("[%w_%-]") or result:sub(finish + 1, finish + 1):match("[%w%.%-_]") then
			table.insert(kept, mount)
		else
			table.insert(kept, change.name .. "@" .. change.to)
			count += 1
		end
		from = finish + 1
	end
	table.insert(kept, result:sub(from))
	result = table.concat(kept)
	if source then
		local base = repository(source)
		for _, kind in { "blob", "tree" } do
			swap(
				escape(base .. "/" .. kind .. "/" .. change.from .. "/"),
				base .. "/" .. kind .. "/" .. change.to .. "/"
			)
		end
	end
	return result, count
end

local function valid(rev: string): boolean
	return rev:match("^v%d+%.%d+%.%d+$") ~= nil or (#rev == 40 and rev:match("^%x+$") ~= nil)
end

local function plan(manifest: string, requested: { [string]: string }): ({ Change }?, string?)
	local current = pins(manifest)
	local changes: { Change } = {}
	for name, rev in requested do
		local pin = current[name]
		if not pin then
			return nil, "pkg.luau pins no " .. name .. ": add the dependency first"
		end
		if not valid(rev) then
			return nil, name .. "=" .. rev .. " is not a release tag or a full commit"
		end
		if pin.rev ~= rev then
			table.insert(changes, { name = name, from = pin.rev, to = rev })
		end
	end
	table.sort(changes, function(left: Change, right: Change): boolean
		return left.name < right.name
	end)
	return changes, nil
end

local function tagCommit(listing: string, tag: string): string?
	local direct: string? = nil
	for sha, ref in listing:gmatch("(%x+)%s+refs/tags/(%S+)") do
		if ref == tag .. "^{}" then
			return sha
		elseif ref == tag then
			direct = sha
		end
	end
	return direct
end

local function audit(pin: Recorded, listing: string, newest: boolean): (Audit?, string?)
	local wanted = pin.rev
	if newest and pin.follows == nil then
		wanted = latest(listing) or pin.rev
	end
	local current = tagCommit(listing, pin.rev)
	local target = tagCommit(listing, wanted)
	if not current or not target then
		return nil, pin.source .. " has no tag " .. (if current then wanted else pin.rev)
	end
	return { rev = wanted, commit = target, behind = wanted ~= pin.rev, moved = current ~= pin.commit }, nil
end

local function latestFor(
	current: Pins,
	listings: { [string]: string },
	explicit: { [string]: string }
): { [string]: string }
	local requested = table.clone(explicit)
	for name, pin in current do
		local listing = listings[name]
		if requested[name] == nil and listing and not commit(pin.rev) then
			requested[name] = latest(listing) or pin.rev
		end
	end
	return requested
end

local function follow(
	current: Pins,
	requested: { [string]: string },
	explicit: { [string]: string },
	declared: { [string]: Pins }
): ({ [string]: string }?, string?)
	local resolved = table.clone(requested)
	local decided: { [string]: string } = {}
	local leaders: { string } = {}
	for leader in declared do
		table.insert(leaders, leader)
	end
	table.sort(leaders)
	for _, leader in leaders do
		local names: { string } = {}
		for name in declared[leader] do
			table.insert(names, name)
		end
		table.sort(names)
		for _, name in names do
			local want = declared[leader][name].rev
			if current[name] and current[leader] then
				if explicit[name] and explicit[name] ~= want then
					local target = resolved[leader] or current[leader].rev
					return nil,
						("%s=%s conflicts with %s %s, which declares %s %s"):format(
							name,
							explicit[name],
							leader,
							target,
							name,
							want
						)
				end
				local earlier = decided[name]
				if earlier and declared[earlier][name].rev ~= want then
					return nil,
						("%s and %s declare different revisions of %s (%s and %s); pin releases that agree"):format(
							earlier,
							leader,
							name,
							declared[earlier][name].rev,
							want
						)
				end
				decided[name] = leader
				resolved[name] = want
			end
		end
	end
	return resolved, nil
end

local function exists(source: string, rev: string, fetch: (source: string, rev: string) -> string?): (string?, string?)
	if not valid(rev) then
		return nil, rev .. " is not a release tag or a full commit"
	end
	local manifest = fetch(source, if commit(rev) then rev else "refs/tags/" .. rev)
	if manifest == nil then
		return nil, source .. " has no " .. rev
	end
	return manifest, nil
end

return table.freeze({
	audit = audit,
	declares = declares,
	exists = exists,
	follow = follow,
	latest = latest,
	latestFor = latestFor,
	pins = pins,
	plan = plan,
	rewrite = rewrite,
	tagCommit = tagCommit,
	valid = valid,
})
