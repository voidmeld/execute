--!strict

local parser = require("@std/syntax/parser")
local syntax = require("@std/syntax")
local visitor = require("@std/syntax/visitor")

type Names = { [string]: boolean }
type Map = { [string]: string }
type Counts = { [string]: number }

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

local function audit(
	pins: Map,
	configured: Map,
	used: Names,
	registered: { string },
	rules: (string) -> { string }
): { string }
	local failures = {}
	for name, revision in pins do
		local alias = configured[name]
		local mount = alias and alias:gsub("^%./", ""):gsub("/$", "")
		if mount ~= "packages/" .. name and mount ~= ".lpm/" .. name .. "@" .. revision then
			table.insert(failures, ".config.luau: bind @" .. name .. " to the installed " .. revision .. " package")
		else
			for _, path in rules(assert(mount)) do
				if not table.find(registered, path) then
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

return table.freeze({ aliases = aliases, imports = imports, audit = audit, compare = compare })
