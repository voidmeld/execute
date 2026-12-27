--!strict

local json = require("@std/json")
local parser = require("@std/syntax/parser")
local syntax = require("@std/syntax")
local visitor = require("@std/syntax/visitor")

type Names = { [string]: boolean }
type Map = { [string]: string }
type Counts = { [string]: number }
export type Entry = { read name: string, read type: string }
export type DefinitionsLock = { read url: string, read sha256: string, read path: string }
export type DefinitionsHost = {
	read exists: (string) -> boolean,
	read read: (string) -> string,
	read sha256: (string) -> string,
	read fetch: (url: string, path: string) -> boolean,
	read fallback: (() -> string?)?,
	read write: ((path: string, bytes: string) -> ())?,
}
export type Disk = {
	read exists: (string) -> boolean,
	read listDirectory: (string) -> { read [number]: Entry },
}

local function aliases(source: string): Map
	local result: Map = {}
	local walk = visitor.create()
	walk.visitExprTable = function(node: syntax.CstExprTable): boolean
		for _, entry in node.entries do
			if entry.kind == "record" and entry.key.text == "aliases" and entry.value.tag == "table" then
				for _, alias in entry.value.entries do
					if alias.value.tag == "string" then
						if alias.kind == "record" then
							result[alias.key.text] = alias.value.value.text
						elseif alias.kind == "general" and alias.key.tag == "string" then
							result[alias.key.value.text] = alias.value.value.text
						end
					end
				end
			end
		end
		return true
	end
	visitor.visitBlock(parser.parse(source).root, walk)
	return result
end

local function imports(root: syntax.CstStatBlock, used: Names)
	local walk = visitor.create()
	walk.visitExprCall = function(node: syntax.CstExprCall): boolean
		local arg = node.arguments[1]
		if node.func.tag == "global" and node.func.name.text == "require" and arg and arg.tag == "string" then
			local target = arg.value.text
			local name = target:match("^@([%w_.%-]+)") or target:match("^%.%.[%./]*packages/([%w_.%-]+)")
			if name then
				used[name] = true
			end
		end
		return true
	end
	visitor.visitBlock(root, walk)
end

local function installedRules(mount: string, disk: Disk): { string }
	local paths = {}
	for _, prefix in { "/src/checks/lint-rules/", "/checks/lint-rules/" } do
		local folder = mount .. prefix
		if disk.exists(folder) then
			for _, entry in disk.listDirectory(folder) do
				if entry.type == "file" and entry.name:match("%.luau$") then
					table.insert(paths, folder .. entry.name)
				end
			end
		end
	end
	table.sort(paths)
	return paths
end

local function installedMount(configured: Map, name: string, revision: string): (string?, string?)
	local mount = (configured[name] or ""):gsub("^%./", ""):gsub("/$", "")
	if mount == "packages/" .. name or mount == ".lpm/" .. name .. "@" .. revision then
		return mount, nil
	end
	return nil, ".config.luau: bind @" .. name .. " to the installed " .. revision .. " package"
end

local function audit(
	pins: Map,
	configured: Map,
	used: Names,
	registered: { string },
	rules: (string) -> { string }
): { string }
	local failures = {}
	local registeredSet: { [string]: boolean } = {}
	for _, path in registered do
		registeredSet[path] = true
	end
	for name, revision in pins do
		local mount, problem = installedMount(configured, name, revision)
		if not mount then
			table.insert(failures, assert(problem))
		else
			for _, path in rules(mount) do
				if not registeredSet[path] then
					table.insert(failures, "lint.config.luau: add " .. path .. " to rulepaths")
				end
			end
		end
		if not used[name] then
			table.insert(failures, "pkg.luau: require @" .. name .. " in maintained source or remove its pin")
		end
	end
	table.sort(failures)
	return failures
end

local function compare(current: Counts, limits: Counts): ({ string }, { string })
	local increases, reductions = {}, {}
	for key, count in current do
		if count > (limits[key] or 0) then
			table.insert(increases, key .. " exceeds " .. tostring(limits[key] or 0) .. " with " .. tostring(count))
		end
	end
	for key, count in limits do
		if (current[key] or 0) < count then
			table.insert(reductions, key)
		end
	end
	table.sort(increases)
	table.sort(reductions)
	return increases, reductions
end

local ROBLOX_ALIASES: { [string]: boolean } = { self = true, game = true }
local VENDOR_SEGMENTS: { [string]: boolean } = {
	[".lpm"] = true,
	packages = true,
	Packages = true,
	vendor = true,
	node_modules = true,
}

local function normalizePath(value: string): string
	local slashed = value:gsub("\\", "/"):gsub("^%./", ""):gsub("/+$", "")
	return slashed
end

local function isVendorPath(value: string): boolean
	for segment in value:gmatch("[^/]+") do
		if VENDOR_SEGMENTS[segment] then
			return true
		end
	end
	return false
end

local function collectRojoPaths(node: unknown, out: { string })
	if type(node) ~= "table" then
		return
	end
	for key, value in node do
		if key == "$path" and type(value) == "string" then
			local cleaned = normalizePath(value)
			if cleaned ~= "" and not isVendorPath(cleaned) then
				table.insert(out, cleaned)
			end
		elseif type(key) == "string" and key:sub(1, 1) ~= "$" and not VENDOR_SEGMENTS[key] then
			collectRojoPaths(value, out)
		end
	end
end

local function rojoRuntimePaths(projectSource: string): { string }
	local ok, decoded = pcall(json.deserialize, projectSource)
	if not ok or type(decoded) ~= "table" then
		return {}
	end
	local tree: unknown = nil
	for key, value in decoded do
		if key == "tree" then
			tree = value
			break
		end
	end
	local paths: { string } = {}
	collectRojoPaths(tree, paths)
	table.sort(paths)
	return paths
end

local function underRoot(file: string, root: string): boolean
	return file == root or file:sub(1, #root + 1) == root .. "/"
end

local function runtimeAliasAudit(files: { string }, read: (string) -> string, roots: { string }): { string }
	local failures: { string } = {}
	local cleanedRoots: { string } = {}
	for _, root in roots do
		local cleaned = normalizePath(root)
		if cleaned ~= "" then
			table.insert(cleanedRoots, cleaned)
		end
	end
	for _, rawPath in files do
		local file = normalizePath(rawPath)
		if file:match("%.verify%.luau$") or isVendorPath(file) then
			continue
		end
		local mapped = false
		for _, root in cleanedRoots do
			if underRoot(file, root) then
				mapped = true
				break
			end
		end
		if not mapped then
			continue
		end
		local source = read(rawPath)
		if not source:find("@", 1, true) then
			continue
		end
		local seen: { [string]: boolean } = {}
		local walk = visitor.create()
		walk.visitExprCall = function(node: syntax.CstExprCall): boolean
			local arg = node.arguments[1]
			if node.func.tag == "global" and node.func.name.text == "require" and arg and arg.tag == "string" then
				local alias = arg.value.text:match("^@([%w_.%-]+)")
				if alias ~= nil and not ROBLOX_ALIASES[alias] and not seen[alias] then
					seen[alias] = true
					table.insert(
						failures,
						file
							.. ": Lute-only require '@"
							.. alias
							.. "' fails in Roblox runtime; use relative or Instance paths"
					)
				end
			end
			return true
		end
		visitor.visitBlock(parser.parse(source).root, walk)
	end
	table.sort(failures)
	return failures
end

local function runtimeFiles(files: { string }, roots: { string }): ({ string }, { string })
	local cleanedRoots: { string } = {}
	for _, root in roots do
		local cleaned = normalizePath(root)
		if cleaned ~= "" then
			table.insert(cleanedRoots, cleaned)
		end
	end
	local runtime: { string }, other: { string } = {}, {}
	for _, rawPath in files do
		local file = normalizePath(rawPath)
		local mapped = false
		if not file:match("%.verify%.luau$") and not isVendorPath(file) then
			for _, root in cleanedRoots do
				if underRoot(file, root) then
					mapped = true
					break
				end
			end
		end
		if mapped then
			table.insert(runtime, rawPath)
		else
			table.insert(other, rawPath)
		end
	end
	return runtime, other
end

local function duplicates(lock: string): { string }
	local revisions: { [string]: { string } } = {}
	for key in lock:gmatch('%["([^"@]+@[^"]+)"%]%s*=') do
		local name, rev = assert(key:match("^[^@]+")), assert(key:match("@(.+)$"))
		local known = revisions[name] or {}
		if not table.find(known, rev) then
			table.insert(known, rev)
		end
		revisions[name] = known
	end
	local failures: { string } = {}
	for name, known in revisions do
		if #known > 1 then
			table.sort(known)
			table.insert(
				failures,
				("pkg.lock.luau: %s resolves at %s; pin %s to the revision its dependent declares"):format(
					name,
					table.concat(known, " and "),
					name
				)
			)
		end
	end
	table.sort(failures)
	return failures
end

local function definitions(lock: DefinitionsLock, host: DefinitionsHost): (string?, string?)
	if host.exists(lock.path) and host.sha256(host.read(lock.path)) == lock.sha256 then
		return lock.path, nil
	end
	if host.fallback ~= nil then
		local cached = host.fallback()
		if cached ~= nil and cached ~= "" and host.exists(cached) then
			local bytes = host.read(cached)
			if host.sha256(bytes) == lock.sha256 then
				if host.write ~= nil then
					host.write(lock.path, bytes)
					return lock.path, nil
				end
				return cached, nil
			end
		end
	end
	if not host.fetch(lock.url, lock.path) or not host.exists(lock.path) then
		return nil, "could not fetch " .. lock.url .. " to " .. lock.path
	end
	local digest = host.sha256(host.read(lock.path))
	if digest ~= lock.sha256 then
		return nil, lock.path .. " has sha256 " .. digest .. " and the lock expects " .. lock.sha256
	end
	return lock.path, nil
end

return table.freeze({
	aliases = aliases,
	imports = imports,
	audit = audit,
	compare = compare,
	installedMount = installedMount,
	installedRules = installedRules,
	definitions = definitions,
	duplicates = duplicates,
	rojoRuntimePaths = rojoRuntimePaths,
	runtimeFiles = runtimeFiles,
	runtimeAliasAudit = runtimeAliasAudit,
})
