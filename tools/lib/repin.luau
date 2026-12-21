--!strict

export type Pins = { [string]: { source: string, rev: string } }
export type Change = { name: string, from: string, to: string }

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

local function repository(source: string): string
	return (source:gsub("/+$", ""):gsub("%.git$", ""))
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
			table.insert(pieces, text:sub(cursor, start - 1))
			table.insert(pieces, replaced)
			cursor = start + #body
			count += hits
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
		if result:sub(finish + 1, finish + 1):match("[%w%.%-_]") then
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

return table.freeze({ latest = latest, pins = pins, plan = plan, rewrite = rewrite, valid = valid })
