--!strict

local Stall = {}

Stall.LSOF = "/usr/sbin/lsof"
Stall.PS = "/bin/ps"
Stall.CENSUS = { Stall.PS, "-Aww", "-o", "pid=,ppid=,uid=,etime=,%cpu=,comm=" }

export type Record = { suffix: string, bytes: string }
export type Worker = { id: string, pid: number?, startedAt: number, lastProgressAt: number?, detail: string? }
export type WatchPolicy = { quietSeconds: number, maxSeconds: number? }
export type Finding = { id: string, pid: number?, reason: string, stalledSeconds: number, detail: string? }
export type ReapResult = { reaped: { Finding }, kept: { string } }
export type Process = {
	pid: number,
	parent: number,
	uid: number,
	ageSeconds: number,
	cpuPercent: number,
	executable: string,
	name: string,
}
export type OrphanPolicy = { names: { string }, uid: number, minAgeSeconds: number }
export type OrphanResult = { reaped: { Process }, kept: { Process } }

local BLOCKING_TYPES: { [string]: boolean } = { FIFO = true, PIPE = true }

function Stall.channelRows(lsof: string): { string }
	local rows: { string } = {}
	for line in string.gmatch(lsof, "[^\n]+") do
		local fd, kind = string.match(line, "^%S+%s+%d+%s+%S+%s+(%S+)%s+(%S+)")
		if fd ~= nil and kind ~= nil and BLOCKING_TYPES[kind] then
			table.insert(rows, line)
		end
	end
	return rows
end

function Stall.summary(lsof: string): string
	local count = 0
	for line in string.gmatch(lsof, "[^\n]+") do
		if string.match(line, "^%S+%s+%d+%s+") ~= nil and string.sub(line, 1, 7) ~= "COMMAND" then
			count += 1
		end
	end
	local channels = Stall.channelRows(lsof)
	local names: { string } = {}
	for _, row in channels do
		local fd, kind = string.match(row, "^%S+%s+%d+%s+%S+%s+(%S+)%s+(%S+)")
		table.insert(names, ("%s:%s"):format(tostring(fd), tostring(kind)))
	end
	return ("open_fds=%d channels=%d [%s]"):format(count, #channels, table.concat(names, ","))
end

function Stall.records(pid: number, run: (argv: { string }) -> string?): { Record }
	local target = tostring(pid)
	local lsof = run({ Stall.LSOF, "-nP", "-p", target }) or ""
	local state = run({ Stall.PS, "-o", "pid=,ppid=,stat=,wchan=,etime=,rss=,%cpu=", "-p", target }) or ""
	return {
		{ suffix = ".lsof.txt", bytes = lsof },
		{ suffix = ".state.txt", bytes = state .. Stall.summary(lsof) .. "\n" },
	}
end

function Stall.detect(workers: { Worker }, now: number, policy: WatchPolicy, alive: ((number) -> boolean)?): { Finding }
	assert(policy.quietSeconds >= 0, "expected a nonnegative quietSeconds")
	assert(policy.maxSeconds == nil or policy.maxSeconds >= 0, "expected a nonnegative maxSeconds")
	local findings: { Finding } = {}
	for _, worker in workers do
		local quiet = math.max(0, now - (worker.lastProgressAt or worker.startedAt))
		local runtime = math.max(0, now - worker.startedAt)
		if worker.pid ~= nil and alive ~= nil and not alive(worker.pid) then
			table.insert(findings, {
				id = worker.id,
				pid = worker.pid,
				reason = "dead",
				stalledSeconds = quiet,
				detail = worker.detail,
			})
		elseif policy.maxSeconds ~= nil and runtime >= policy.maxSeconds then
			table.insert(findings, {
				id = worker.id,
				pid = worker.pid,
				reason = "runtime-cap",
				stalledSeconds = runtime,
				detail = worker.detail,
			})
		elseif quiet >= policy.quietSeconds then
			table.insert(findings, {
				id = worker.id,
				pid = worker.pid,
				reason = "no-progress",
				stalledSeconds = quiet,
				detail = worker.detail,
			})
		end
	end
	table.sort(findings, function(left: Finding, right: Finding): boolean
		if left.stalledSeconds ~= right.stalledSeconds then
			return left.stalledSeconds > right.stalledSeconds
		end
		return left.id < right.id
	end)
	return findings
end

function Stall.reap(
	workers: { Worker },
	now: number,
	policy: WatchPolicy,
	alive: ((number) -> boolean)?,
	cleanup: (Finding) -> ()
): ReapResult
	local findings = Stall.detect(workers, now, policy, alive)
	local flagged: { [string]: boolean } = {}
	for _, finding in findings do
		flagged[finding.id] = true
		cleanup(finding)
	end
	local kept: { string } = {}
	for _, worker in workers do
		if not flagged[worker.id] then
			table.insert(kept, worker.id)
		end
	end
	return { reaped = findings, kept = kept }
end

function Stall.elapsed(value: string): number?
	local days, clock = value:match("^(%d+)%-(.+)$")
	local hours, minutes, seconds = (clock or value):match("^(%d+):(%d+):(%d+)$")
	if hours == nil then
		minutes, seconds = (clock or value):match("^(%d+):(%d+)$")
	end
	local m, s = tonumber(minutes), tonumber(seconds)
	if m == nil or s == nil then
		return nil
	end
	return (tonumber(days) or 0) * 86400 + (tonumber(hours) or 0) * 3600 + m * 60 + s
end

function Stall.census(output: string): { Process }
	local found: { Process } = {}
	for line in output:gmatch("[^\r\n]+") do
		local id, owner, user, elapsed, cpu, executable =
			line:match("^%s*(%d+)%s+(%d+)%s+(%d+)%s+(%S+)%s+([%d.]+)%s+(.-)%s*$")
		local pid, parent, uid, cpuPercent = tonumber(id), tonumber(owner), tonumber(user), tonumber(cpu)
		local ageSeconds = Stall.elapsed(elapsed or "")
		local name = (executable or ""):match("[^/]+$")
		if pid and parent and uid and cpuPercent and ageSeconds and executable and name then
			table.insert(found, {
				pid = pid,
				parent = parent,
				uid = uid,
				ageSeconds = ageSeconds,
				cpuPercent = cpuPercent,
				executable = executable,
				name = name,
			})
		end
	end
	return found
end

function Stall.orphans(processes: { Process }, policy: OrphanPolicy): { Process }
	assert(#policy.names > 0, "name the helper daemons that may be orphaned")
	assert(policy.minAgeSeconds >= 0, "expected a nonnegative minAgeSeconds")
	local parents: { [number]: boolean } = {}
	for _, item in processes do
		parents[item.parent] = true
	end
	local found: { Process } = {}
	for _, item in processes do
		if
			item.pid > 1
			and item.parent == 1
			and item.uid == policy.uid
			and item.ageSeconds >= policy.minAgeSeconds
			and not parents[item.pid]
			and table.find(policy.names, item.name)
		then
			table.insert(found, item)
		end
	end
	return found
end

function Stall.reapOrphans(
	policy: OrphanPolicy,
	run: (argv: { string }) -> string?,
	signal: (pid: number, name: string) -> boolean
): OrphanResult?
	local first = run(Stall.CENSUS)
	if first == nil then
		return nil
	end
	local result: OrphanResult = { reaped = {}, kept = {} }
	local function stillPresent(seen: Process): boolean
		for _, item in Stall.orphans(Stall.census(run(Stall.CENSUS) or ""), policy) do
			if item.pid == seen.pid and item.executable == seen.executable and item.ageSeconds >= seen.ageSeconds then
				return true
			end
		end
		return false
	end
	for _, seen in Stall.orphans(Stall.census(first), policy) do
		table.insert(if stillPresent(seen) and signal(seen.pid, "TERM") then result.reaped else result.kept, seen)
	end
	return result
end

return Stall
