--!strict
local Command = require("./command-result")
local Setup = require("../../extensions/luau/worker-setup")

export type Options = { path: string?, branch: string?, base: string, check: boolean }
export type Workspace = {
	repo: string,
	branchPrefix: string,
	config: (base: string) -> Setup.Config,
	after: { Setup.Step },
	command: (options: Options) -> { string },
}
export type Host = { setup: Setup.Host, log: (string) -> () }

local USAGE = "[<worktree-path> [--branch=<name>]] [--base=<ref>] [--check]"
local Bootstrap = {}

Bootstrap.USAGE = USAGE

function Bootstrap.parse(arguments: { string }, base: string): (Options?, string?)
	local options: Options = { base = base, check = false }
	for _, argument in arguments do
		local name, value = argument:match("^%-%-(%l+)=(.+)$")
		if argument == "--check" then
			options.check = true
		elseif name == "base" and value then
			options.base = value
		elseif name == "branch" and value then
			options.branch = value
		elseif argument:sub(1, 1) == "-" or argument == "" or options.path ~= nil then
			return nil, "usage: " .. USAGE
		else
			options.path = argument
		end
	end
	if options.branch ~= nil and options.path == nil then
		return nil, "--branch needs a worktree path"
	end
	return options, nil
end

local function report(host: Host, outcome: Setup.StepOutcome)
	host.log(("%s %s: %s"):format(outcome.status, outcome.name, outcome.detail))
end

local function named(options: Options, path: string, workspace: Workspace, host: Host): number
	local target = if path:sub(1, 1) == "/" then path else workspace.repo .. "/" .. path
	local leaf = target:match("([^/]+)/*$")
	if leaf == nil then
		host.log("FAIL worktree: expected a worktree path below a directory")
		return 1
	end
	local outcome = Setup.ensureWorktree({
		repo = workspace.repo,
		path = target,
		branch = options.branch or (workspace.branchPrefix .. leaf),
		base = options.base,
	}, host.setup)
	report(host, outcome)
	if outcome.status == "FAIL" then
		return 1
	end
	local prepared = host.setup.run(workspace.command(options), target)
	for line in (prepared.stdout .. "\n" .. prepared.stderr):gmatch("[^\r\n]+") do
		host.log(line)
	end
	return Command.code(prepared)
end

function Bootstrap.run(options: Options, workspace: Workspace, host: Host): number
	if options.path ~= nil then
		return named(options, options.path, workspace, host)
	end
	local config = workspace.config(options.base)
	if options.check then
		local findings = Setup.freshness(config, host.setup)
		for _, finding in findings do
			host.log(Setup.describeFinding(finding))
		end
		host.log(if #findings == 0 then "workspace is current" else ("workspace has %d stale items"):format(#findings))
		return if #findings == 0 then 0 else 1
	end
	local outcomes = Setup.prepareCheckout(config, host.setup, workspace.after)
	for _, outcome in outcomes do
		report(host, outcome)
	end
	local failures = Setup.failureCount(outcomes)
	host.log(
		if failures == 0 then "workspace is ready" else ("workspace is not ready: %d failed steps"):format(failures)
	)
	return if failures == 0 then 0 else 1
end

return table.freeze(Bootstrap)
