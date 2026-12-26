--!strict

local Stall = {}

Stall.LSOF = "/usr/sbin/lsof"
Stall.PS = "/bin/ps"

export type Record = { suffix: string, bytes: string }
export type Worker = { id: string, pid: number?, startedAt: number, lastProgressAt: number?, detail: string? }
export type WatchPolicy = { quietSeconds: number, maxSeconds: number? }
export type Finding = { id: string, pid: number?, reason: string, stalledSeconds: number, detail: string? }
export type ReapResult = { reaped: { Finding }, kept: { string } }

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

return Stall
