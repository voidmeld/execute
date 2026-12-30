--!strict
local Command = require("./command-result")
local fs = require("@std/fs")
local process = require("@std/process")
export type Entry = { pid: number, parent: number, stopped: boolean, cpu: string, command: string }
local function parsePid(value: string): number
	assert(string.match(value, "^[1-9]%d*$"), "expected a positive process ID")
	local pid = assert(tonumber(value))
	assert(math.isfinite(pid), "expected a finite process ID")
	return pid
end
local function alive(pid: number): boolean
	local result = process.run({ "ps", "-p", tostring(pid), "-o", "stat=" })
	if Command.code(result) == 1 and result.stderr == "" and not string.find(result.stdout, "%S") then
		return false
	end
	assert(Command.passed(result), "could not inspect PID " .. pid .. ": " .. result.stderr)
	local state = assert(string.match(result.stdout, "%S"), "missing process state for PID " .. pid)
	return state ~= "Z"
end
local function reported(file: string): boolean
	return fs.exists(file) and fs.type(file) == "file"
end
local CENSUS = { "ps", "-Aww", "-o", "pid=,ppid=,stat=,time=,command=" }
local function tree(census: string, root: number): { Entry }
	local children: { [number]: { number } } = {}
	local found: { Entry } = {}
	local function append(at: number)
		local line = census:sub(at, (census:find("\n", at, true) or #census + 1) - 1)
		local id, parent, state, cpu, command = line:match("^%s*(%d+)%s+(%d+)%s+(%S+)%s+(%S+)%s+(.-)%s*$")
		if id and parent and state and cpu and command and state:sub(1, 1) ~= "Z" then
			local pid = assert(tonumber(id))
			found[if pid == root then 1 else #found + 1] = {
				pid = pid,
				parent = assert(tonumber(parent)),
				stopped = state:sub(1, 1) == "T",
				cpu = cpu,
				command = command,
			}
		end
	end
	local at = 1
	while at <= #census do
		local id, parent = census:match("^[ \t\r\v\f]*(%d+)[ \t\r\v\f]+(%d+)", at)
		local owner = tonumber(parent)
		if tonumber(id) == root then
			append(at)
		elseif owner then
			children[owner] = children[owner] or {}
			table.insert(children[owner], at)
		end
		at = (census:find("\n", at, true) or #census + 1) + 1
	end
	local index = 1
	while index <= #found do
		local rows = children[found[index].pid]
		if rows then
			for _, offset in rows do
				append(offset)
			end
		end
		index += 1
	end
	return found
end
type Capture = ({ string }, process.ProcessRunOptions?) -> process.ProcessResult
local function processes(root: number, capture: Capture?): { Entry }
	local run: Capture = capture or process.run
	local census = run(CENSUS, { timeout = 60 })
	assert(Command.passed(census), "could not list processes: " .. census.stderr)
	return tree(census.stdout, root)
end
local function killTree(root: number)
	assert(root > 1 and root % 1 == 0, "expected a process ID above 1")
	local stopped: { [number]: boolean } = {}
	local order: { number } = {}
	for _ = 1, 5 do
		local fresh = false
		for _, entry in processes(root) do
			if not stopped[entry.pid] then
				fresh = true
				stopped[entry.pid] = true
				table.insert(order, entry.pid)
				process.run({ "kill", "-STOP", tostring(entry.pid) })
			end
		end
		if not fresh then
			break
		end
	end
	for _, pid in order do
		process.run({ "kill", "-KILL", tostring(pid) })
	end
end
return {
	parsePid = parsePid,
	alive = alive,
	reported = reported,
	tree = tree,
	processes = processes,
	killTree = killTree,
}
