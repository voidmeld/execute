--!strict

local Command = require("../../tools/lib/command-result")

local ToolBinaries = {}

local function pin(manifest: string, name: string, source: string): string?
	local tools = false
	for line in manifest:gmatch("[^\r\n]+") do
		if line:match("^%s*%[") then
			tools = line:match("^%s*%[tools%]%s*$") ~= nil
		elseif tools then
			local packageName, version = line:match("^%s*" .. name .. '%s*=%s*"([^"@]+)@(%d[%w%.%-]*)"%s*$')
			if packageName == source then
				return version
			end
		end
	end
	return nil
end

function ToolBinaries.resolve(macos: boolean, home: string?, manifest: string, executable: (string) -> boolean)
	local bins = { lute = "lute", rojo = "rojo", git = "git" }
	if not macos then
		return bins
	end
	local git = "/Applications/Xcode.app/Contents/Developer/usr/bin/git"
	if executable(git) then
		bins.git = git
	end
	if home and home:sub(1, 1) == "/" then
		local root = home .. "/.rokit/tool-storage/"
		local function rokit(name: string, source: string): string
			local version = pin(manifest, name, source)
			if version then
				local path = root .. source .. "/" .. version .. "/" .. name
				if executable(path) then
					return path
				end
			end
			return name
		end
		bins.lute = rokit("lute", "luau-lang/lute")
		bins.rojo = rokit("rojo", "rojo-rbx/rojo")
	end
	return bins
end

type Files = {
	read exists: (string) -> boolean,
	read type: (string) -> string,
	read readFileToString: (string) -> string,
}
type Process = {
	read env: { [string]: string },
	read run: ({ string }, nil) -> Command.Ended,
}

function ToolBinaries.project(macos: boolean, fs: Files, process: Process)
	local manifest = if macos and fs.exists("rokit.toml") then fs.readFileToString("rokit.toml") else ""
	return ToolBinaries.resolve(macos, process.env.HOME, manifest, function(path)
		return fs.exists(path)
			and fs.type(path) == "file"
			and Command.passed(process.run({ "/bin/test", "-x", path }, nil))
	end)
end

return table.freeze(ToolBinaries)
