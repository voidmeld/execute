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
	["examples/release-single-place.luau"] = { "verdict.ok" },
	["examples/ship.luau"] = { "build.ok", "outcome.ok" },
	["extensions/roblox/cloud-selftest.luau"] = { "job.ok" },
	["extensions/roblox/cloud-credentials.luau"] = { "fields.ok" },
	["extensions/roblox/open-cloud.luau"] = { "response.ok" },
	["extensions/roblox/test-transaction.luau"] = { "outcome.ok", "final.ok" },
	["extensions/roblox/publish-smoke.luau"] = { "reading.ok" },
	["templates/product/ecosystem/src/server/main.server.luau.template"] = { "begin().ok", "close().ok" },
	["tools/lib/check-runner.luau"] = { "Command.timedOut" },
	["tools/lib/checkout-check.luau"] = { "record.exitcode" },
	["tools/lib/derived-cache.luau"] = { "job.ok" },
	["tools/lib/lane-owners.luau"] = { "deps.signal" },
	["tools/lib/lane-runs.luau"] = { "deps.signal" },
	["tools/lib/phase-timing.luau"] = { "phase.ok" },
	["tools/lib/promotion.luau"] = { "outcome.ok" },
	["tools/lib/release-pipeline.luau"] = { "job.ok" },
	["tools/lib/release-verdict.luau"] = { "check.ok", "verdict.ok" },
}
local function receiver(expression: syntax.CstExpr): string
	if expression.tag == "local" then
		return expression.token.text
	elseif expression.tag == "global" then
		return expression.name.text
	elseif expression.tag == "indexname" then
		return expression.index.text
	elseif expression.tag == "call" then
		return receiver(expression.func) .. "()"
	end
	return "(expression)"
end
local findings: { string } = {}
local currentPath = ""
local function read(line: number, name: string, field: string): boolean
	local use = name .. "." .. field
	if FIELDS[field] and not table.find(RECORDS[currentPath] or {}, use) then
		table.insert(findings, ("%s:%d reads %s: use CommandResult from %s"):format(currentPath, line, use, OWNER))
	end
	return true
end
local walk = visitor.create()
walk.visitExprIndexName = function(node: syntax.CstExprIndexName): boolean
	return read(node.index.location.beginLine, receiver(node.expression), node.index.text)
end
walk.visitExprIndexExpr = function(node: syntax.CstExprIndexExpr): boolean
	local index = node.index
	return index.tag ~= "string" or read(node.location.beginLine, receiver(node.expression), index.value.text)
end
for _, path in Repository.selected({ untracked = true, suffixes = { ".luau", ".luau.template" } }) do
	if path == OWNER or path:find(".verify.luau", 1, true) then
		continue
	end
	local source = fs.readFileToString(path)
	if
		not source:find("ok", 1, true)
		and not source:find("exitcode", 1, true)
		and not source:find("signal", 1, true)
		and not source:find("timedOut", 1, true)
	then
		continue
	end
	currentPath = path
	visitor.visitBlock(parser.parseBlock(source), walk)
end
Finish("check-command-results", findings)
