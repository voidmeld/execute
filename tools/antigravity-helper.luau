--!strict
local fs = require("@std/fs")
local io = require("@std/io")
local net = require("@std/net")
local process = require("@std/process")
local task = require("@std/task")
local Antigravity = require("./lib/antigravity-harness")

local function fail(code: number, message: string): number
	io.ewrite("antigravity: " .. message .. "\n")
	return code
end

local deps: Antigravity.Deps = {
	readFile = function(path: string): string?
		return if fs.exists(path) then fs.readFileToString(path) else nil
	end,
	listDirectory = function(path: string): { string }
		local names = {}
		if fs.exists(path) then
			for _, entry in fs.listDirectory(path) do
				table.insert(names, entry.name)
			end
		end
		return names
	end,
	post = function(url: string, headers: { [string]: string }, body: string): (number, string)
		local ok, response = pcall(function(): net.Response
			return net.request(url, { method = "POST", headers = headers, body = body, timeout = 60 })
		end)
		if not ok then
			return 0, tostring(response)
		end
		return response.status, response.body
	end,
	now = function(): number
		return os.time()
	end,
	sleep = function(seconds: number)
		task.wait(seconds)
	end,
}

local function main(): number
	local request, report, usage = Antigravity.parseArgs({ table.unpack(process.args, 2) })
	if not request or not report then
		return fail(2, usage or "invalid arguments")
	end
	local prompt = fs.readFileToString("/dev/stdin")
	if string.match(prompt, "^%s*$") then
		return fail(2, "expected the brief on standard input")
	end
	request.prompt = prompt
	local connection, refusal = Antigravity.connect(tostring(process.homedir()), deps)
	if not connection then
		return fail(3, refusal or "Antigravity is not running")
	end
	local conversation, problem = Antigravity.start(connection, request)
	if not conversation then
		return fail(1, problem or "the conversation did not start")
	end
	print(("antigravity: started conversation %s in %s"):format(conversation, table.concat(request.workspaces, ", ")))
	local stop = process.onSignal("SIGTERM", function()
		Antigravity.cancel(connection, conversation)
		process.exit(fail(143, "stopped; cancelled conversation " .. conversation))
	end)
	local result = Antigravity.wait(connection, conversation, request, deps)
	stop:close()
	fs.writeStringToFile(report, result.report)
	print(("antigravity: %s conversation %s; report %s"):format(result.outcome, conversation, report))
	return if result.outcome == "done" then 0 else 1
end

process.exit(main())
