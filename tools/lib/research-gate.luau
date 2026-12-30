--!strict
local PathText = require("../../extensions/luau/path-text")
local Command = require("./command-result")
type Args = { string }
export type Config = {
	tools: string,
	surface: { [string]: Args }?,
	evidence: { [string]: Args }?,
	cloneCommand: Args,
	agentic: string?,
	bloat: string?,
}
export type Host = {
	run: (Args) -> Command.Ended & { stdout: string, stderr: string },
	read: (string) -> string?,
	exists: ((string) -> boolean)?,
	cleanClone: ({ command: Args }) -> Args,
}
return function(config: Config, host: Host, fast: boolean?): Args
	local errors: Args = {}
	local function run(argv: Args): string
		local result = host.run(argv)
		if
			not Command.passed(result)
			or (argv[2] == "lint" and (result.stderr ~= "" or result.stdout:find("Error linting file", 1, true)))
		then
			table.insert(errors, table.concat(argv, " ") .. " failed\n" .. result.stdout .. result.stderr)
		end
		return result.stdout
	end
	local extra: { [string]: string } = {
		links = "--all",
		agentic = config.agentic or "tools/agentic.policy",
		bloat = config.bloat or "tools/bloat.policy",
	}
	for _, name in { "links", "agentic", "comments", "no-any", "bloat" } do
		local argv = { "lute", "run", config.tools .. "/check-" .. name .. ".luau" }
		if extra[name] then
			table.insert(argv, extra[name])
		end
		run(argv)
	end
	local files: Args = {}
	local exists = host.exists or host.read
	for path in
		run({ "git", "ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", "*.luau", "*.lua" }):gmatch(
			"[^%z]+"
		)
	do
		if path ~= "pkg.lock.luau" and exists(path) then
			table.insert(files, path)
		end
	end
	if #files > 0 then
		local analyze = { "luau-lsp", "analyze", "--platform=standard", "--flag:LuauSolverV2=true" }
		table.insert(analyze, "--ignore=**/.lute/**")
		table.insert(analyze, "--ignore=**/.lpm/**")
		for _, argv in { { "stylua", "--check" }, { "lute", "lint", "-c", "lint.config.luau" }, analyze } do
			table.move(files, 1, #files, #argv + 1, argv)
			run(argv)
		end
	end
	local read = if config.surface and config.evidence then PathText.cached(host.read) else host.read
	for path, required in config.surface or {} do
		local text = read(path)
		if not text then
			table.insert(errors, path .. " is missing")
			continue
		end
		for _, fragment in required do
			if not text:find(fragment, 1, true) then
				table.insert(errors, path .. " missing " .. fragment)
			end
		end
	end
	for path, labels in config.evidence or {} do
		local text = read(path)
		if not text then
			table.insert(errors, path .. " is missing")
			continue
		end
		local found = false
		for label in text:gmatch("%[([^%]\r\n]+)%]") do
			if table.find(labels, label) then
				found = true
				break
			end
		end
		if not found then
			table.insert(errors, path .. " needs an evidence label from " .. table.concat(labels, ", "))
		end
	end
	if not fast and #errors == 0 then
		return host.cleanClone({ command = config.cloneCommand })
	end
	return errors
end
