--!strict

local fs = require("@std/fs")
local Checks = require("@verify/src/checks")
local Config = require("./checks-config")
local Finish = require("./lib/check-result")
local Surfaces = require("./public-surfaces")

local pages: { string } = { Config.publicSurface.docs }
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
local combined = ".lute/tmp/public-surface.md"
fs.createDirectory(".lute/tmp", { makeParents = true })
fs.writeStringToFile(combined, docs)

local surface = table.clone(Config.publicSurface)
surface.docs = combined
local findings = Checks.publicSurface(surface)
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
