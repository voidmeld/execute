--!strict

local Promotion = require("./promotion")

export type Host = {
	read: (string) -> string?,
	batch: ({ string }) -> string?,
	resolve: (string) -> string,
}

local function immutable(revision: string): boolean
	return #revision == 40 and revision:match("^[0-9a-f]+$") ~= nil
end

local function new(host: Host)
	local cache: { [string]: { value: string? } } = {}
	local function read(revision: string, path: string): string?
		local key = revision .. ":" .. path
		local stable = immutable(revision)
		if stable and cache[key] then
			return cache[key].value
		end
		local bytes = host.read(key)
		local value = if bytes then host.resolve(bytes) else nil
		if stable then
			cache[key] = { value = value }
		end
		return value
	end

	local function prefetch(revision: string, paths: { string })
		if not immutable(revision) then
			return
		end
		local wanted = {}
		local seen: { [string]: boolean } = {}
		for _, path in paths do
			local key = revision .. ":" .. path
			if not cache[key] and not seen[key] and not path:find("[\r\n]") then
				seen[key] = true
				table.insert(wanted, key)
			end
		end
		if #wanted == 0 then
			return
		end
		local bytes = host.batch(wanted)
		local entries = if bytes then Promotion.sourceEntries(bytes, #wanted) else nil
		if entries then
			for index, entry in entries do
				if entry.kind == "missing" then
					cache[wanted[index]] = {}
				elseif entry.kind == "blob" then
					cache[wanted[index]] = { value = host.resolve(assert(entry.bytes)) }
				end
			end
		end
	end
	return { read = read, prefetch = prefetch }
end

return { new = new }
