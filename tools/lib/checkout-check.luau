--!strict
local Runner = require("./check-runner")
local Load = require("./host-load")
local Pass = require("../../extensions/luau/pass-records")
local Check = {}
local OLD_END = "\nrecorded\n"
local END = "\n" .. Pass.sealed("recorded\n")
export type Record = {
	state: string,
	source: string,
	tree: string,
	root: string,
	owner: number,
	checkout: string,
	exitcode: number?,
	last: string,
	log: string,
}
function Check.decode(bytes: string?): Record?
	if bytes == nil or bytes:sub(-#END) ~= END then
		return nil
	end
	local state, source, tree, root, owner, checkout, exitcode, last, log =
		string.match(bytes, "^(%l+)\n(%x+)\n(%x+)\n([^\n]+)\n(%d+)\n(%x+)\n(%-?%d*)\n([^\n]*)\n([^\n]*)\n[^\n]+\n$")
	local ownerPid = tonumber(owner)
	if
		state == nil
		or source == nil
		or tree == nil
		or root == nil
		or ownerPid == nil
		or checkout == nil
		or exitcode == nil
		or last == nil
		or log == nil
	then
		return nil
	end
	return {
		state = state,
		source = source,
		tree = tree,
		root = root,
		owner = ownerPid,
		checkout = checkout,
		exitcode = tonumber(exitcode),
		last = last,
		log = log,
	}
end

function Check.encode(record: Record): string
	local fields = {
		record.state,
		record.source,
		record.tree,
		record.root,
		tostring(record.owner),
		record.checkout,
		if record.exitcode == nil then "" else tostring(record.exitcode),
		record.last,
		record.log,
	}
	return table.concat(fields, "\n") .. END
end

export type Candidate = { read source: string, read tree: string, read root: string? }
export type Reader = {
	read: (string) -> string?,
	alive: (number) -> boolean,
	wait: () -> (),
	checkout: (string) -> string?,
	passLine: string,
}

function Check.bound(bytes: string?, candidate: Candidate): Record?
	local record = Check.decode(bytes)
	return if record
			and record.source == candidate.source
			and record.tree == candidate.tree
			and record.root == candidate.root
		then record
		else nil
end

function Check.failed(record: Record, passLine: string): boolean
	return record.state == "done" and (record.exitcode ~= 0 or record.last ~= passLine)
end

function Check.join(reader: Reader, path: string, candidate: Candidate): Record?
	if candidate.root == nil then
		return nil
	end
	local unread = 0
	while true do
		local bytes = reader.read(path)
		if bytes == nil or bytes:sub(-#OLD_END) == OLD_END then
			return nil
		end
		local record = Check.decode(bytes)
		if record == nil then
			unread += 1
			if unread >= 20 then
				return nil
			end
		elseif record.state ~= "running" or not reader.alive(record.owner) then
			break
		end
		reader.wait()
	end
	local record = Check.bound(reader.read(path), candidate)
	if record == nil or record.state ~= "done" then
		return nil
	end
	return if Check.failed(record, reader.passLine) or reader.checkout(record.root) == record.checkout
		then record
		else nil
end

export type Run = { close: () -> (), settle: () -> (), failure: () -> string? }
export type Worker = {
	cache: Runner.Cache?,
	name: string?,
	load: Load.Probe?,
	alone: Runner.Alone?,
	diagnostics: ((log: string) -> string)?,
	owner: number,
	ready: () -> Candidate?,
	busy: () -> boolean,
	spawn: (() -> ()) -> (),
	wait: () -> (),
	finish: (boolean) -> (),
	checkout: (string) -> string?,
	write: (Record) -> (),
	log: (string) -> (),
	label: string,
	run: (string) -> (number, string, string),
	passLine: string,
}

function Check.start(worker: Worker): Run
	local closed, running = false, false
	local finished: Record? = nil
	local function work(candidate: Candidate)
		local root = assert(candidate.root)
		local checkout = assert(worker.checkout(root), "extended checkout unreadable")
		if closed then
			return
		end
		local record: Record = {
			state = "running",
			source = candidate.source,
			tree = candidate.tree,
			root = root,
			owner = worker.owner,
			checkout = checkout,
			last = "",
			log = "",
		}
		running = true
		worker.write(record)
		worker.log(worker.label .. " source=" .. candidate.source)
		local ran, problem = pcall(function()
			local function run(): Runner.Result
				local code, last, log = worker.run(root)
				record.exitcode, record.last, record.log = code, last, log
				local passed = code == 0 and last == worker.passLine
				local detail = if not passed and worker.diagnostics then worker.diagnostics(log) else last
				return {
					exitcode = if passed then 0 elseif code == 0 then 1 else code,
					stdout = detail,
					stderr = "",
				}
			end
			local options: Runner.Options = {
				label = worker.label,
				load = worker.load or Load.system,
				log = worker.log,
				alone = worker.alone,
				run = run,
			}
			if worker.cache then
				local name = assert(worker.name, "supply the release check identity")
				local _, reused = Runner.check(options, worker.cache, root, name, candidate.tree)
				if reused then
					record.exitcode, record.last, record.log = 0, worker.passLine, ""
				end
			else
				Runner.run(options)
			end
			record.state = "done"
		end)
		if not ran then
			record.state = "unavailable"
		end
		finished = record
		worker.write(record)
		worker.log(
			("%s %s exit=%s%s"):format(
				worker.label,
				record.state,
				tostring(record.exitcode),
				if ran then "" else " " .. tostring(problem)
			)
		)
	end
	worker.spawn(function()
		while not closed do
			local read, candidate = pcall(worker.ready)
			if read and candidate ~= nil then
				local checked, busy = pcall(worker.busy)
				if checked and not busy then
					local ok, problem = pcall(work, candidate)
					if not ok then
						worker.log(worker.label .. " unavailable " .. tostring(problem))
					end
					running = false
					return
				end
			end
			worker.wait()
		end
	end)
	return {
		close = function()
			closed = true
		end,
		settle = function()
			closed = true
			if running then
				worker.finish(true)
				while running do
					worker.wait()
				end
			end
			worker.finish(false)
		end,
		failure = function()
			local record = finished
			return if record and Check.failed(record, worker.passLine) then record.log else nil
		end,
	}
end

return Check
