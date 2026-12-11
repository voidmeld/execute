--!strict
local Quota = require("./lane-quota")

export type Models = { heavy: string, medium: string, light: string }
export type Efforts = { heavy: string?, medium: string?, light: string? }
export type Harness = {
	engine: string,
	command: string?,
	models: Models,
	efforts: Efforts?,
	args: (string, string, string, string?) -> { string },
	reportOnStdout: boolean,
	lastMessagePath: ((string) -> string)?,
	promptFlag: string?,
	exhaustedUntil: (string, number) -> number?,
}
export type Options = {
	engine: string?,
	effortInModel: boolean?,
	command: string?,
	models: Models,
	efforts: Efforts?,
	worktree: ((string) -> string)?,
	retrySeconds: number?,
}

local CliHarnesses = {}

CliHarnesses.LIMITS = table.freeze({
	"usage limit",
	"hit your limit",
	"rate limit",
	"quota exceeded",
	"quota exhausted",
	"insufficient quota",
	"429",
})
CliHarnesses.IGNORED = table.freeze({ "^warning:", "^tokens used$", "^[%d,]+$" })
CliHarnesses.ANTIGRAVITY_LIMITS = table.freeze({
	"usage limit",
	"rate limit",
	"quota exceeded",
	"quota exhausted",
	"out of quota",
	"resource_exhausted",
	"resource exhausted",
	"429",
})

local function worktreeOf(options: Options, tree: string): string
	return if options.worktree then options.worktree(tree) else tree
end

local function lastMessagePath(report: string): string
	return report:gsub("%.txt$", "") .. ".last-message"
end

function CliHarnesses.codex(options: Options): Harness
	return {
		engine = "codex",
		command = options.command,
		models = options.models,
		efforts = options.efforts,
		reportOnStdout = false,
		lastMessagePath = lastMessagePath,
		args = function(tree: string, report: string, model: string, effort: string?): { string }
			local args = { "exec", "--dangerously-bypass-approvals-and-sandbox", "-m", model }
			if effort then
				table.insert(args, "-c")
				table.insert(args, "model_reasoning_effort=" .. effort)
			end
			for _, word in { "-C", worktreeOf(options, tree), "--output-last-message", lastMessagePath(report), "-" } do
				table.insert(args, word)
			end
			return args
		end,
		exhaustedUntil = Quota(CliHarnesses.LIMITS, CliHarnesses.IGNORED, options.retrySeconds or 3600),
	}
end

function CliHarnesses.claude(options: Options): Harness
	return {
		engine = "claude-cli",
		command = options.command or "claude",
		models = options.models,
		efforts = options.efforts,
		reportOnStdout = true,
		args = function(tree: string, _report: string, model: string, effort: string?): { string }
			local args = { "-p", "--model", model, "--dangerously-skip-permissions", "--output-format", "text" }
			if effort then
				table.insert(args, "--effort")
				table.insert(args, effort)
			end
			table.insert(args, "--add-dir")
			table.insert(args, worktreeOf(options, tree))
			return args
		end,
		exhaustedUntil = Quota(CliHarnesses.LIMITS, CliHarnesses.IGNORED, options.retrySeconds or 3600),
	}
end

function CliHarnesses.antigravity(options: Options): Harness
	return {
		engine = options.engine or "antigravity-cli",
		command = options.command or "agy",
		models = options.models,
		efforts = options.efforts,
		reportOnStdout = true,
		promptFlag = "--print",
		args = function(tree: string, _report: string, model: string, effort: string?): { string }
			local id = if options.effortInModel then model .. "-" .. (effort or "medium") else model
			local args = {
				"--model",
				id,
				"--output-format",
				"text",
				"--dangerously-skip-permissions",
			}
			if effort and not options.effortInModel then
				table.insert(args, "--effort")
				table.insert(args, effort)
			end
			table.insert(args, "--add-dir")
			table.insert(args, worktreeOf(options, tree))
			return args
		end,
		exhaustedUntil = Quota(CliHarnesses.ANTIGRAVITY_LIMITS, CliHarnesses.IGNORED, options.retrySeconds or 3600),
	}
end

return table.freeze(CliHarnesses)
