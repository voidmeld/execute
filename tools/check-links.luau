--!strict

local Command = require("./lib/command-result")
local fs = require("@std/fs")
local Destination = require("./lib/markdown-destination")
local process = require("@std/process")

local function fail(message: string): never
	error("execute links: " .. message, 0)
end

local function run(arguments: { string }): string
	local result = process.run(arguments)
	if not Command.passed(result) then
		fail(("command failed: %s\n%s"):format(table.concat(arguments, " "), result.stderr))
	end
	return result.stdout
end

local function trackedFiles(): { string }
	local files: { string } = {}
	for path in string.gmatch(run({ "git", "ls-files", "--cached", "--others", "--exclude-standard" }), "[^\r\n]+") do
		if string.match(path, "%.md$") and fs.exists(path) then
			table.insert(files, path)
		end
	end
	table.sort(files)
	return files
end

local packed: { [string]: boolean }? = nil

local function available(path: string): boolean
	return packed == nil or packed[path] == true
end

local anchorCache: { [string]: { [string]: boolean } } = {}
local textCache: { [string]: string } = {}

local function readMarkdown(path: string): string
	local cached = textCache[path]
	if cached == nil then
		cached = fs.readFileToString(path)
		textCache[path] = cached
	end
	return cached
end

local function checkLinks(files: { string })
	for _, path in files do
		if string.match(path, "%.md$") then
			local fenced = false
			local prose: { string } = {}
			for line in string.gmatch(readMarkdown(path) .. "\n", "([^\r\n]*)\r?\n") do
				if string.match(line, "^%s*```") or string.match(line, "^%s*~~~") then
					fenced = not fenced
				elseif not fenced then
					table.insert(prose, line)
					local reference = string.match(line, "^%s*%[[^]]+%]:%s*(%S+)")
					if reference ~= nil then
						Destination.check(path, reference, anchorCache, available)
					end
				end
			end
			for target in string.gmatch(table.concat(prose, "\n"), "%b[]%(([^%)]+)%)") do
				Destination.check(path, target, anchorCache, available)
			end
		end
	end
	print("links: Markdown relative links and anchors resolve")
end

local function checkPacked()
	local entries: { [string]: boolean } = {}
	local files: { string } = {}
	for path in string.gmatch(run({ "lute", "pkg", "publish", "--list" }), "[^\r\n]+") do
		entries[path] = true
		local parent = Destination.dirname(path)
		while parent ~= "" do
			entries[parent] = true
			parent = Destination.dirname(parent)
		end
		if path ~= "PUBLISHED_README.md" or fs.exists(path) then
			table.insert(files, path)
		end
	end
	assert(entries["README.md"], "missing package README")
	packed = entries
	checkLinks(files)
	packed = nil
end

local mode = process.args[2]
if mode == "--packed" then
	checkPacked()
elseif mode == "--all" then
	checkLinks(trackedFiles())
	checkPacked()
else
	checkLinks(trackedFiles())
end
