--!strict

local Stall = {}

Stall.LSOF = "/usr/sbin/lsof"
Stall.PS = "/bin/ps"

export type Record = { suffix: string, bytes: string }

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

return Stall
