--!strict

local Path = require("@std/path")
local json = require("@std/json")

type Entry = { name: string, rev: string?, sourceKind: string, source: string, installPath: string }
type Lock = {
	packages: { [string]: Entry },
	dependencies: { [string]: string }?,
	devDependencies: { [string]: string }?,
}
type Manifest = { package: { version: string?, metadata: { license: string? }? } }
type Host = {
	read: (string) -> string?,
	list: (string) -> { string },
	manifest: (string) -> Manifest,
}

local Notices = {}

local function packageRoot(entry: Entry, key: string, store: string): (string, string?)
	if entry.sourceKind == "path" then
		return entry.source, nil
	end
	local folder, content = entry.installPath:match("^@pkg/([^/]+)/(.+)$")
	assert(folder and content and folder ~= "." and folder ~= "..", key .. " has an invalid pkg.lock.luau installPath")
	return store .. "/" .. folder, if content == "." then nil else content
end

local function appendText(lines: { string }, field: string, value: string)
	table.insert(lines, ("\t\t%s = %q,"):format(field, value))
end

function Notices.render(host: Host, lock: Lock, store: string): string
	local keys = {}
	for key in lock.packages do
		table.insert(keys, key)
	end
	table.sort(keys)
	local lines = { "--!strict", "", "return {" }
	for _, key in keys do
		local entry = lock.packages[key]
		local root, content = packageRoot(entry, key, store)
		local licensePath = root .. "/LICENSE"
		local license = host.read(licensePath)
		assert(
			license and license:find("%S"),
			key .. " needs a nonempty " .. licensePath .. "; run lute pkg install --vendor"
		)
		local manifest = host.manifest(root .. "/pkg.luau").package
		local id = manifest.metadata and manifest.metadata.license
		assert(type(id) == "string" and id:find("%S"), key .. " needs pkg.luau package.metadata.license")
		local rev = entry.rev or manifest.version
		assert(type(rev) == "string" and rev:find("%S"), key .. " needs a locked revision or a local package version")
		table.insert(lines, ("\t[%q] = {"):format(key))
		appendText(lines, "name", entry.name)
		appendText(lines, "version", rev)
		appendText(lines, "license", id)
		appendText(lines, "licenseText", license)
		table.insert(lines, "\t\tthirdPartyNotices = {")
		local paths = {}
		for _, prefix in if content then { "", content .. "/" } else { "" } do
			for _, name in host.list(root .. "/" .. prefix) do
				if name == "THIRD_PARTY_NOTICES" or name:match("^THIRD_PARTY_NOTICES%.[^/]+$") then
					table.insert(paths, prefix .. name)
				end
			end
		end
		table.sort(paths)
		for _, path in paths do
			local bytes = assert(host.read(root .. "/" .. path), key .. " is missing " .. path)
			table.insert(lines, ("\t\t\t[%q] = %q,"):format(path, bytes))
		end
		table.insert(lines, "\t\t},")
		table.insert(lines, "\t},")
	end
	table.insert(lines, "}")
	table.insert(lines, "")
	return table.concat(lines, "\n")
end

local function child(node: json.Value?, key: string): json.Value?
	local object = if node ~= nil then json.asObject(node) else nil
	return if object then object[key] else nil
end

local function relative(root: string, dir: string, file: string): string
	return (Path.format(Path.relative(root, Path.resolve(dir, (file:gsub("\\", "/"))))):gsub("\\", "/"))
end

function Notices.checkProject(lock: Lock, project: json.Value, file: string, output: string, mirror: string?)
	local root = Path.format(Path.resolve("."))
	local directory = Path.dirname(Path.resolve(root, file))
	local tree = child(project, "tree")
	local storage = child(tree, "ReplicatedStorage")
	local notice = child(storage, "ThirdPartyNotices")
	local mount = child(notice, "$path")
	local className = child(notice, "$className")
	assert(
		type(mount) == "string"
			and mount:match("%.luau$")
			and relative(root, directory, mount) == relative(root, root, output)
			and (className == nil or className == "ModuleScript"),
		file .. " must mount " .. output .. " as ReplicatedStorage.ThirdPartyNotices (ModuleScript)"
	)
	local packageKeys: { [string]: string } = {}
	for key in lock.packages do
		local encoded = key:gsub("[^%w%-_%.@]", function(character: string): string
			return ("%%%02X"):format(string.byte(character))
		end)
		packageKeys[encoded] = key
	end
	local aliases: { [string]: string } = {}
	for _, group in { lock.dependencies or {}, lock.devDependencies or {} } do
		for alias, key in group do
			aliases[alias] = key
		end
	end
	local function inspect(node: json.Value?)
		local object = if node ~= nil then json.asObject(node) else nil
		if object == nil then
			return
		end
		local path = object["$path"]
		if type(path) == "string" then
			local normalized = relative(root, directory, path)
			local packageDirectory, name = normalized:match("^([^/]+)/([^/]+)")
			assert(normalized ~= ".lpm" and normalized ~= mirror, file .. " must mount packages individually")
			if name and (packageDirectory == ".lpm" or packageDirectory == mirror) then
				local key = if packageDirectory == ".lpm" then packageKeys[name] else aliases[name]
				assert(
					key and lock.packages[key],
					("%s mounts %s without a package in pkg.lock.luau; lock the package and regenerate %s"):format(
						file,
						path,
						output
					)
				)
			end
		end
		for name, instance in object do
			if type(name) == "string" and name:sub(1, 1) ~= "$" then
				inspect(instance)
			end
		end
	end
	inspect(tree)
end

return table.freeze(Notices)
