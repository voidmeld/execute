--!strict
local spec = require("./spec")
local Stall = require("./lib/stall-state")
local LSOF = table.concat({
	"COMMAND   PID    USER   FD   TYPE            DEVICE SIZE/OFF                NODE NAME",
	"lute    88477 runner  cwd    DIR              1,17     1984           163033821 /work",
	"lute    88477 runner    0u   CHR              16,2  0t10432                 345 /dev/ttys004",
	"lute    88477 runner    7u  FIFO 0x0123456789abcdef      0t0                   0 ->0xfedcba9876543210",
	"lute    88477 runner    9r  PIPE 0x1111111111111111    16384                   0 ->0x2222222222222222",
	"lute    88477 runner   11u   REG              1,17  8736198           123456789 /work/output",
}, "\n")
local CENSUS = table.concat({
	"    1     0     0 09-00:00:00   0.1 /sbin/launchd",
	"   50     1   501 03-01:02:03   0.0 /Apps/My Tool.app/helper-daemon",
	"   51    90   501 03-01:02:03   0.0 /Apps/My Tool.app/helper-daemon",
	"   52     1   501       04:05   0.0 /Apps/My Tool.app/helper-daemon",
	"   53     1   502 03-00:00:00   0.0 /Apps/My Tool.app/helper-daemon",
	"   54     1   501 03-00:00:00   0.0 /Apps/My Tool.app/helper-daemon",
	"   55    54   501    01:00:00   0.0 /bin/sh",
	"   56     1   501 03-00:00:00   0.0 /Apps/My Tool.app/helper-daemon-ui",
	"   90     1   501 03-01:02:03  12.5 /Apps/agent",
	"unreadable row",
}, "\n")
local ORPHANS: Stall.OrphanPolicy = { names = { "helper-daemon" }, uid = 501, minAgeSeconds = 3600 }

return spec(function(it, expect, describe)
	describe("stalled process evidence", function()
		it("finds the FIFO and pipe descriptors that could block the process", function()
			local rows = Stall.channelRows(LSOF)
			expect(#rows):toBe(2)
			expect(string.find(rows[1], "FIFO", 1, true) ~= nil):toBe(true)
			expect(string.find(rows[2], "PIPE", 1, true) ~= nil):toBe(true)
		end)

		it("summarises open descriptors and channels on one line", function()
			expect(Stall.summary(LSOF)):toBe("open_fds=5 channels=2 [7u:FIFO,9r:PIPE]")
			expect(Stall.summary("")):toBe("open_fds=0 channels=0 []")
		end)

		it("records the descriptor list and the process state for a stalled process", function()
			local asked: { string } = {}
			local records = Stall.records(88477, function(argv: { string }): string?
				table.insert(asked, table.concat(argv, " "))
				return if argv[1] == Stall.LSOF then LSOF else "88477 88476 S kqueue 02:01:03 51200 0.0\n"
			end)
			expect(#records):toBe(2)
			expect(records[1].suffix):toBe(".lsof.txt")
			expect(records[1].bytes):toBe(LSOF)
			expect(records[2].suffix):toBe(".state.txt")
			expect(string.find(records[2].bytes, "kqueue", 1, true) ~= nil):toBe(true)
			expect(string.find(records[2].bytes, "channels=2", 1, true) ~= nil):toBe(true)
			expect(asked[1]):toBe(Stall.LSOF .. " -nP -p 88477")
			expect(string.find(asked[2], "-p 88477", 1, true) ~= nil):toBe(true)
		end)

		it("still records a state file when the inspection tools produce nothing", function()
			local records = Stall.records(1, function(): string?
				return nil
			end)
			expect(records[1].bytes):toBe("")
			expect(records[2].bytes):toBe("open_fds=0 channels=0 []\n")
		end)

		it("detects dead, capped and quiet workers and reaps them through an injected cleanup callback", function()
			local workers: { Stall.Worker } = {
				{ id = "healthy", pid = 10, startedAt = 900, lastProgressAt = 980 },
				{ id = "quiet", pid = 20, startedAt = 400, lastProgressAt = 600, detail = "waiting on shard" },
				{ id = "dead", pid = 30, startedAt = 950, lastProgressAt = 960 },
				{ id = "capped", pid = 40, startedAt = 100, lastProgressAt = 990 },
			}
			local live: { [number]: boolean } = { [10] = true, [20] = true, [40] = true }
			local cleaned: { string } = {}
			local result = Stall.reap(workers, 1000, { quietSeconds = 300, maxSeconds = 800 }, function(pid)
				return live[pid] == true
			end, function(finding)
				table.insert(cleaned, finding.id .. ":" .. finding.reason)
			end)
			expect(result.kept):toEqual({ "healthy" })
			expect(cleaned):toEqual({ "capped:runtime-cap", "quiet:no-progress", "dead:dead" })
			expect(result.reaped[1].stalledSeconds):toBe(900)
			expect(result.reaped[2].detail):toBe("waiting on shard")
			expect(result.reaped[3].pid):toBe(30)
			local badPolicy: Stall.WatchPolicy = { quietSeconds = -1 }
			expect(pcall(Stall.detect, workers, 1000, badPolicy, nil)):toBe(false)
		end)

		it("finds only old, childless, same-user daemons that launchd adopted under an exact name", function()
			expect(Stall.elapsed("04:05")):toBe(245)
			expect(Stall.elapsed("01:00:00")):toBe(3600)
			expect(Stall.elapsed("03-01:02:03")):toBe(262923)
			expect(Stall.elapsed("soon")):toBeNil()
			local processes = Stall.census(CENSUS)
			expect(#processes):toBe(9)
			expect(processes[9].cpuPercent):toBe(12.5)
			local found = Stall.orphans(processes, ORPHANS)
			expect(#found):toBe(1)
			expect(found[1].pid):toBe(50)
			expect(found[1].executable):toBe("/Apps/My Tool.app/helper-daemon")
			local unnamed: Stall.OrphanPolicy = { names = {}, uid = 501, minAgeSeconds = 0 }
			expect(pcall(Stall.orphans, processes, unnamed)):toBe(false)
		end)

		it("rechecks each orphan before the signal and keeps one whose process ID changed hands", function()
			local function reap(second: string?, accepted: boolean): (Stall.OrphanResult?, { string })
				local reads = 0
				local sent: { string } = {}
				local result = Stall.reapOrphans(ORPHANS, function(argv): string?
					expect(argv):toEqual(Stall.CENSUS)
					reads += 1
					return if reads == 1 then CENSUS else second
				end, function(pid, name)
					table.insert(sent, pid .. ":" .. name)
					return accepted
				end)
				return result, sent
			end
			local function check(second: string?, accepted: boolean, reaped: number, signals: { string })
				local result, sent = reap(second, accepted)
				assert(result)
				expect(#result.reaped):toBe(reaped)
				expect(#result.kept):toBe(1 - reaped)
				expect(sent):toEqual(signals)
			end
			check(CENSUS, true, 1, { "50:TERM" })
			check(CENSUS, false, 0, { "50:TERM" })
			check(nil, true, 0, {})
			check("50 90 501 03-01:02:04 0.0 /Apps/My Tool.app/helper-daemon", true, 0, {})
			check("50 1 501 02:00:00 0.0 /Apps/My Tool.app/helper-daemon", true, 0, {})
			check("50 1 501 03-01:02:04 0.0 /Other/helper-daemon", true, 0, {})
			expect(Stall.reapOrphans(ORPHANS, function(): string?
				return nil
			end, function()
				return true
			end)):toBeNil()
		end)
	end)
end)
