--!strict

local fs = require("@std/fs")
local Checks = require("@verify/src/checks")
local Config = require("./checks-config")
local Finish = require("./lib/check-result")
local Surfaces = require("./public-surfaces")

local index = Config.publicSurface.docs
local pages: { string } = if type(index) == "string" then { index } else table.clone(index)
for _, entry in fs.listDirectory("docs/api") do
	if entry.name:match("%.md$") then
		table.insert(pages, "docs/api/" .. entry.name)
	end
end
table.sort(pages)
local texts: { string } = {}
for _, page in pages do
	table.insert(texts, fs.readFileToString(page))
end
local docs = table.concat(texts, "\n")

local findings = Checks.publicSurface({
	docs = pages,
	codeReferences = Config.publicSurface.codeReferences,
	includeTypes = Config.publicSurface.includeTypes,
	packages = Config.publicSurface.packages,
})
local function types(prefix: string, entry: string)
	for name in string.gmatch(fs.readFileToString(entry), "export%s+type%s+([%w_]+)") do
		local qualified = prefix .. "." .. name
		if string.find(docs, "`" .. qualified .. "`", 1, true) == nil then
			table.insert(findings, qualified .. " is an exported type but undocumented")
		end
	end
end
for _, package in Config.publicSurface.packages do
	types(package.prefix, package.entry)
end
for _, callable in Surfaces.callables do
	if string.find(docs, "`" .. callable.prefix .. "(", 1, true) == nil then
		table.insert(findings, callable.prefix .. " is an exported function but undocumented")
	end
	types(callable.prefix, callable.entry)
end
table.sort(findings)
Finish("check-public-surface", findings)
