--!strict

local Policy = require("@execute/tools/lib/product-lint")
local fs = require("@std/fs")

type Pins = { read [string]: { read source: string, read rev: string } }
export type Manifest = { read dependencies: Pins?, read dev_dependencies: Pins? }

local repositories = {
	["voidmeld/compose"] = true,
	["josha/facet"] = true,
	["voidmeld/play"] = true,
	["voidmeld/generate"] = true,
	["voidmeld/verify"] = true,
}

local function rulepaths(manifest: Manifest, disk: typeof(fs), localRules: { string }?): { string }
	local aliases = Policy.aliases(disk.readFileToString(".config.luau"))
	local result = table.clone(localRules or {})
	local installed: { string } = {}
	for _, pins in { manifest.dependencies or {}, manifest.dev_dependencies or {} } do
		for name, pin in pins do
			local source = pin.source:lower():gsub("/$", ""):gsub("%.git$", ""):gsub("^https://github%.com/", "")
			if not repositories[source] then
				continue
			end
			local mount, problem = Policy.installedMount(aliases, name, pin.rev)
			assert(mount, problem)
			assert(disk.exists(mount), "missing " .. mount .. ": install the locked packages before lint")
			for _, path in Policy.installedRules(mount, disk) do
				if not table.find(result, path) and not table.find(installed, path) then
					table.insert(installed, path)
				end
			end
		end
	end
	table.sort(installed)
	table.move(installed, 1, #installed, #result + 1, result)
	return result
end

return table.freeze({ rulepaths = rulepaths })
