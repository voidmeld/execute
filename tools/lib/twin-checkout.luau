--!strict
local Command = require("./command-result")

export type Entry = { name: string, directory: boolean, modified: number }
export type Snapshot = { name: string, modified: number }
export type Host = {
	run: (command: { string }, cwd: string) -> Command.Ended & { read stdout: string, read stderr: string },
	exists: (path: string) -> boolean,
	list: (directory: string) -> { Entry },
	createDirectory: (path: string) -> (),
	move: (from: string, to: string) -> (),
	remove: (path: string) -> (),
	inUse: () -> string,
}
export type Spec = {
	repo: string,
	builds: string,
	commit: string,
	active: string?,
	exclude: { string }?,
	setup: (scratch: string) -> (),
}
export type Keep = { builds: string, active: string, recent: number, marker: string?, lock: string? }
export type Reading = { reachable: boolean, generation: string?, commit: string? }
export type Sync = {
	commit: string,
	stamp: () -> string,
	read: () -> Reading,
	restart: () -> (),
	wait: () -> (),
	clock: () -> number,
	seconds: number,
}

local DISCARDED = "discarded-"
local SCRATCH = "checkout"
local STAGING = "preparing"
local Twin = {}

function Twin.isCommit(name: string): boolean
	return (#name == 40 or #name == 64) and name:match("^[0-9a-f]+$") ~= nil
end

local function run(host: Host, command: { string }, cwd: string)
	local result = host.run(command, cwd)
	if not Command.passed(result) then
		error(table.concat(command, " ") .. ": " .. result.stderr .. result.stdout, 0)
	end
end

function Twin.stage(host: Host, spec: Spec): string
	assert(Twin.isCommit(spec.commit), "expected a full commit ID")
	local slot = spec.builds .. "/" .. spec.commit
	if host.exists(slot) then
		return slot
	end
	local scratch, staging = spec.builds .. "/" .. SCRATCH, spec.builds .. "/" .. STAGING
	host.createDirectory(spec.builds)
	if host.exists(scratch) then
		run(host, { "git", "checkout", "--detach", spec.commit }, scratch)
	else
		run(host, { "git", "worktree", "add", "--detach", scratch, spec.commit }, spec.repo)
	end
	spec.setup(scratch)
	if host.exists(staging) then
		host.remove(staging)
	end
	local copy = { "rsync", "-rcL", "--exclude=/.git" }
	for _, path in spec.exclude or {} do
		table.insert(copy, "--exclude=" .. path)
	end
	if spec.active and Twin.isCommit(spec.active) and host.exists(spec.builds .. "/" .. spec.active) then
		table.insert(copy, "--link-dest=" .. spec.builds .. "/" .. spec.active)
	end
	table.insert(copy, scratch .. "/")
	table.insert(copy, staging .. "/")
	run(host, copy, spec.repo)
	host.move(staging, slot)
	return slot
end

function Twin.held(text: string): { [string]: boolean }
	local held: { [string]: boolean } = {}
	for name in text:gmatch("%f[%w]%x+%f[%W]") do
		if Twin.isCommit(name) then
			held[name] = true
		end
	end
	return held
end

function Twin.stale(snapshots: { Snapshot }, held: { [string]: boolean }, recent: number): { string }
	assert(recent >= 0 and recent % 1 == 0, "expected a whole number of recent snapshots")
	local others: { Snapshot } = {}
	for _, snapshot in snapshots do
		if Twin.isCommit(snapshot.name) and not held[snapshot.name] then
			table.insert(others, snapshot)
		end
	end
	table.sort(others, function(left: Snapshot, right: Snapshot): boolean
		return if left.modified == right.modified then left.name < right.name else left.modified > right.modified
	end)
	local stale: { string } = {}
	for index = recent + 1, #others do
		table.insert(stale, others[index].name)
	end
	return stale
end

function Twin.prune(host: Host, keep: Keep): { string }
	if not Twin.isCommit(keep.active) or not host.exists(keep.builds .. "/" .. keep.active) then
		return {}
	end
	local held: { [string]: boolean } = { [keep.active] = true }
	local snapshots: { Snapshot } = {}
	for _, entry in host.list(keep.builds) do
		local path = keep.builds .. "/" .. entry.name
		if not entry.directory then
			continue
		elseif entry.name:sub(1, #DISCARDED) == DISCARDED and Twin.isCommit(entry.name:sub(#DISCARDED + 1)) then
			host.remove(path)
		elseif Twin.isCommit(entry.name) then
			table.insert(snapshots, { name = entry.name, modified = entry.modified })
			if keep.marker and host.exists(path .. "/" .. keep.marker) then
				held[entry.name] = true
			end
		end
	end
	if #Twin.stale(snapshots, held, keep.recent) == 0 then
		return {}
	end
	for name in Twin.held(host.inUse() .. "\n" .. (keep.lock or "")) do
		held[name] = true
	end
	local stale = Twin.stale(snapshots, held, keep.recent)
	for _, name in stale do
		local discarded = keep.builds .. "/" .. DISCARDED .. name
		host.move(keep.builds .. "/" .. name, discarded)
		host.remove(discarded)
	end
	return stale
end

function Twin.sync(sync: Sync): (string?, string?)
	local generation = sync.stamp()
	local restarted = false
	local observed = "none"
	local deadline = sync.clock() + sync.seconds
	repeat
		local reading = sync.read()
		if reading.reachable then
			observed = reading.generation or "none"
			if reading.generation == generation and reading.commit == sync.commit then
				return generation, nil
			end
		elseif not restarted then
			restarted = true
			generation = sync.stamp()
			sync.restart()
		end
		sync.wait()
	until sync.clock() >= deadline
	return nil, ("twin_not_synced:%s generation=%s expected=%s"):format(sync.commit, observed, generation)
end

return table.freeze(Twin)
