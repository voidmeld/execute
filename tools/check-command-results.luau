--!strict
local Finish = require("./lib/check-result")
local Repository = require("@verify/src/checks/repository")
local fs = require("@std/fs")
local parser = require("@std/syntax/parser")
local syntax = require("@std/syntax/types")
local visitor = require("@std/syntax/visitor")

local OWNER = "tools/lib/command-result.luau"
local FIELDS = { ok = true, exitcode = true, signal = true, timedOut = true }
local RECORDS: { [string]: { string } } = {
	["examples/release-single-place.luau"] = { "verdict" },
	["examples/ship.luau"] = { "build", "outcome" },
	["extensions/roblox/open-cloud.luau"] = { "fields", "response" },
	["extensions/roblox/publish-smoke.luau"] = { "reading" },
	["tools/lib/check-runner.luau"] = { "Command" },
	["tools/lib/checkout-check.luau"] = { "record" },
	["tools/lib/lane-operations.luau"] = { "deps" },
	["tools/lib/phase-timing.luau"] = { "phase" },
	["tools/lib/promotion.luau"] = { "outcome" },
	["tools/lib/release-verdict.luau"] = { "check", "verdict" },
}

local function receiver(expression: syntax.CstExpr): string?
	if expression.tag == "local" then
		return expression.token.text
	elseif expression.tag == "global" then
		return expression.name.text
	elseif expression.tag == "indexname" then
		return expression.index.text
	end
	return nil
end

local findings: { string } = {}
for _, path in Repository.selected({ untracked = true, suffixes = { ".luau" } }) do
	if path == OWNER or path:match("%.verify%.luau$") then
		continue
	end
	local walk = visitor.create()
	walk.visitExprIndexName = function(node: syntax.CstExprIndexName): boolean
		local field, name = node.index.text, receiver(node.expression)
		if FIELDS[field] and not (name and table.find(RECORDS[path] or {}, name)) then
			table.insert(
				findings,
				("%s:%d reads %s.%s: use CommandResult from %s"):format(
					path,
					node.index.location.beginLine,
					name or "(expression)",
					field,
					OWNER
				)
			)
		end
		return true
	end
	visitor.visitBlock(parser.parseBlock(fs.readFileToString(path)), walk)
end
Finish("check-command-results", findings)
