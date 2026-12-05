--!strict
local json = require("@std/json")

local Journal = {}

export type Store = { read: (path: string) -> string?, write: (path: string, bytes: string) -> () }

local function stem(canonical: string): string
	assert(canonical:sub(-5) == ".json", "expected a .json journal path")
	return canonical:sub(1, -6)
end

function Journal.attemptPath(canonical: string, commit: string, suffix: string): string
	return stem(canonical) .. "." .. commit .. "." .. suffix .. ".json"
end

function Journal.attemptParts(canonical: string, path: string): (string?, string?)
	local prefix = stem(canonical) .. "."
	if path:sub(1, #prefix) ~= prefix then
		return nil, nil
	end
	return path:sub(#prefix + 1):match("^([^./\\]+)%.([^/\\]+)%.json$")
end

function Journal.payloadPath(canonical: string, commit: string, extension: string): string
	return stem(canonical) .. "." .. commit .. "." .. extension
end

function Journal.statusSuffix(status: string): string
	return (status:gsub("_", "-")):lower()
end

function Journal.observationPath(
	canonical: string,
	commit: string,
	status: string,
	bytes: string,
	digest: (string) -> string
): string
	return Journal.attemptPath(canonical, commit, status:lower() .. "-" .. digest(bytes))
end

function Journal.write(store: Store, path: string, bytes: string): string?
	if not pcall(store.write, path, bytes) then
		return "receipt_write_failed"
	end
	return if store.read(path) == bytes then nil else "receipt_readback_failed"
end

function Journal.writeOnce(store: Store, path: string, bytes: string): string?
	if store.read(path) ~= nil then
		return "immutable_receipt_exists"
	end
	return Journal.write(store, path, bytes)
end

local function same(left: unknown, right: unknown): boolean
	if type(left) ~= "table" or type(right) ~= "table" then
		return left == right
	end
	local seen: { [unknown]: boolean } = {}
	for key, value in left do
		seen[key] = true
		local found = false
		for otherKey, other in right do
			if otherKey == key then
				found = same(value, other)
				break
			end
		end
		if not found then
			return false
		end
	end
	for key in right do
		if not seen[key] then
			return false
		end
	end
	return true
end

function Journal.sameDocument(left: string?, right: string): boolean
	if left == nil then
		return false
	end
	local leftOk, leftDocument = pcall(json.deserialize, left)
	local rightOk, rightDocument = pcall(json.deserialize, right)
	return leftOk and rightOk and same(leftDocument, rightDocument)
end

function Journal.writeOnceDocument(store: Store, path: string, bytes: string): string?
	local recorded = store.read(path)
	if recorded ~= nil then
		return if Journal.sameDocument(recorded, bytes) then nil else "immutable_receipt_exists"
	end
	if not pcall(store.write, path, bytes) then
		return "receipt_write_failed"
	end
	return if Journal.sameDocument(store.read(path), bytes) then nil else "receipt_readback_failed"
end

function Journal.record(
	store: Store,
	canonical: string,
	commit: string,
	status: string,
	bytes: string,
	observation: boolean,
	digest: (string) -> string
): (string?, string?)
	local immutable = Journal.attemptPath(canonical, commit, Journal.statusSuffix(status))
	local held = status == "HOLD" or status == "REFUSED" or status == "AMBIGUOUS"
	local previous = if observation then store.read(immutable) else nil
	if observation and held and previous ~= nil and previous ~= bytes then
		immutable = Journal.observationPath(canonical, commit, status, bytes, digest)
	end
	local problem = if observation and store.read(immutable) == bytes
		then nil
		else Journal.writeOnce(store, immutable, bytes)
	if problem == nil then
		problem = Journal.write(store, canonical, bytes)
	end
	if problem ~= nil then
		return nil, problem
	end
	return immutable, nil
end

function Journal.epochSeconds(value: unknown): number?
	if type(value) ~= "string" then
		return nil
	end
	local year, month, day, hour, minute, second = value:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d):(%d%d)")
	local y, m, d = tonumber(year), tonumber(month), tonumber(day)
	if y == nil or m == nil or d == nil or m < 1 or m > 12 or d < 1 or d > 31 then
		return nil
	end
	local shifted = if m <= 2 then y - 1 else y
	local era = shifted // 400
	local yearOfEra = shifted - era * 400
	local dayOfYear = (153 * (if m > 2 then m - 3 else m + 9) + 2) // 5 + d - 1
	local dayOfEra = yearOfEra * 365 + yearOfEra // 4 - yearOfEra // 100 + dayOfYear
	local days = era * 146097 + dayOfEra - 719468
	return days * 86400 + (tonumber(hour) or 0) * 3600 + (tonumber(minute) or 0) * 60 + (tonumber(second) or 0)
end

function Journal.landedSince(attemptedAt: number, updateTime: unknown): (boolean?, number?)
	local updated = Journal.epochSeconds(updateTime)
	if updated == nil then
		return nil, nil
	end
	return updated >= math.floor(attemptedAt), updated
end

export type RootHost = {
	readFile: (string) -> string?,
	listDirectory: (string) -> { string },
	createReceipt: (string, string) -> (),
	ensureDirectory: (string) -> (),
}

function Journal.rooted(roots: { string }, host: RootHost)
	local primary = assert(roots[1], "journal requires a primary root")
	return {
		read = function(path: string): string?
			local retained: string? = nil
			for _, root in roots do
				local bytes = host.readFile(root .. "/" .. path)
				if bytes ~= nil then
					assert(retained == nil or retained == bytes, "conflicting journal bytes: " .. path)
					retained = bytes
				end
			end
			return retained
		end,
		list = function(directory: string): { string }
			local paths: { string } = {}
			local seen: { [string]: boolean } = {}
			for _, root in roots do
				for _, name in host.listDirectory(root .. "/" .. directory) do
					local path = directory .. "/" .. name
					if not seen[path] then
						seen[path] = true
						table.insert(paths, path)
					end
				end
			end
			return paths
		end,
		create = function(path: string, bytes: string)
			host.createReceipt(primary .. "/" .. path, bytes)
		end,
		ensureDirectory = function(directory: string)
			host.ensureDirectory(primary .. "/" .. directory)
		end,
	}
end

return Journal
