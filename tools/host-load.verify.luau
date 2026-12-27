--!strict
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local CommandFake = require("../extensions/luau/command-fake")
local HostLoad = require("./lib/host-load")
local Stall = require("./lib/stall-state")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect

	test.describe("host load and swap pressure", function()
		test.it("parses macOS sysctl, Linux meminfo, free swap and memory pressure formats", function()
			local mac = HostLoad.parseSwap("total = 24576.00M  used = 23200.00M  free = 1376.00M  (encrypted)\n")
			expect(mac ~= nil):toBe(true)
			if mac then
				expect(mac.totalMiB):toBe(24576)
				expect(mac.usedMiB):toBe(23200)
				expect(mac.freeMiB):toBe(1376)
				expect(mac.ratio > 0.94):toBe(true)
				expect(mac.dynamic):toBe(true)
			end
			local gib = HostLoad.parseSwap("total = 16.00G  used = 4.00G  free = 12.00G")
			expect(gib ~= nil):toBe(true)
			if gib then
				expect(gib.totalMiB):toBe(16384)
				expect(gib.usedMiB):toBe(4096)
				expect(gib.ratio):toBe(0.25)
				expect(gib.dynamic):toBe(true)
			end
			local linux = HostLoad.parseSwap("MemTotal: 16000000 kB\nSwapTotal: 4194304 kB\nSwapFree: 3145728 kB\n")
			expect(linux ~= nil):toBe(true)
			if linux then
				expect(linux.totalMiB):toBe(4096)
				expect(linux.usedMiB):toBe(1024)
				expect(linux.freeMiB):toBe(3072)
				expect(linux.ratio):toBe(0.25)
				expect(linux.dynamic):toBe(false)
			end
			local freeCmd = HostLoad.parseSwap("Mem: 32768 12000 20768\nSwap: 8192 2048 6144\n")
			expect(freeCmd ~= nil):toBe(true)
			if freeCmd then
				expect(freeCmd.totalMiB):toBe(8192)
				expect(freeCmd.usedMiB):toBe(2048)
				expect(freeCmd.freeMiB):toBe(6144)
				expect(freeCmd.dynamic):toBe(false)
			end
			expect(HostLoad.parseSwap("unrelated text")):toBeNil()
			expect(HostLoad.parseMemoryPressure("1\n")):toBe(1)
			expect(HostLoad.parseMemoryPressure("2\n")):toBe(2)
			expect(HostLoad.parseMemoryPressure("4\n")):toBe(4)
			expect(HostLoad.parseMemoryPressure("0\n")):toBeNil()
			expect(HostLoad.parseMemoryPressure("warn\n")):toBeNil()
		end)

		test.it("probes load, swap and memory pressure through injected command runners", function()
			local fake = CommandFake.new({
				{ argv = { "getconf", "_NPROCESSORS_ONLN" }, result = CommandFake.result("12\n") },
				{
					argv = { "uptime" },
					result = CommandFake.result("10:00 up 2 days, load averages: 14.40 12.00 10.00\n"),
				},
				{
					argv = { "sysctl", "-n", "vm.swapusage" },
					result = CommandFake.result("total = 20480.00M  used = 10240.00M  free = 10240.00M\n"),
				},
				{
					argv = { "sysctl", "-n", "vm.swapusage" },
					result = CommandFake.result("", "sysctl unavailable"),
				},
				{
					argv = { "sysctl", "-n", "kern.memorystatus_vm_pressure_level" },
					result = CommandFake.result("4\n"),
				},
				{
					argv = { "sysctl", "-n", "kern.memorystatus_vm_pressure_level" },
					result = CommandFake.result("", "sysctl unavailable"),
				},
			})
			local sample = HostLoad.probe(fake.run)()
			expect(sample):toEqual({ average = 14.4, cores = 12 })
			expect(HostLoad.high(sample)):toBe(true)
			expect(HostLoad.describe(sample)):toBe("load 14.40 on 12 cores")
			expect(HostLoad.describe(nil)):toBe("load unknown")
			local swap = HostLoad.swapProbe(fake.run)()
			expect(swap):toEqual({ totalMiB = 20480, usedMiB = 10240, freeMiB = 10240, ratio = 0.5, dynamic = true })
			expect(HostLoad.describeSwap(swap)):toBe("swap 50% (10240/20480 MiB, 10240 MiB free)")
			expect(HostLoad.describeSwap({ totalMiB = 0, usedMiB = 0, freeMiB = 0, ratio = 0 })):toBe("swap 0 MiB")
			expect(HostLoad.describeSwap(nil)):toBe("swap unknown")
			expect(HostLoad.swapProbe(fake.run)()):toBeNil()
			expect(HostLoad.memoryPressureProbe(fake.run)()):toBe(4)
			expect(HostLoad.memoryPressureProbe(fake.run)()):toBeNil()
			expect(HostLoad.describeMemoryPressure(nil)):toBe("memory pressure unknown")
			expect(HostLoad.describeMemoryPressure(1)):toBe("memory pressure normal (1)")
			expect(HostLoad.describeMemoryPressure(2)):toBe("memory pressure warn (2)")
			expect(HostLoad.describeMemoryPressure(4)):toBe("memory pressure critical (4)")
			expect(HostLoad.describeMemoryPressure(3)):toBe("memory pressure level 3")
			fake.assertDone()
		end)

		test.it("reports old, quiet processes by real footprint, including compressed memory", function()
			local census = table.concat({
				"42 1 501 02-16:00:00 18.0 /Apps/Editor.app/editor",
				"43 1 501 02-16:00:00 90.0 /Apps/Editor.app/editor",
				"44 1 501 00:30 0.0 /Apps/Editor.app/editor",
				"45 1 501 02-16:00:00 0.0 /Apps/Editor.app/editor",
				"46 1 501 02-16:00:00 0.0 /Apps/other",
				"47 1 501 02-16:00:00 0.0 /Apps/Editor.app/editor",
			}, "\n")
			local top = { "/usr/bin/top", "-l", "1", "-stats", "pid,mem,cmprs" }
			for _, pid in { "42", "43", "44", "45", "47" } do
				table.insert(top, "-pid")
				table.insert(top, pid)
			end
			local memory = "PhysMem: 27G used (4699M wired)\n\nPID    MEM   CMPRS\n"
				.. "42     8192M+ 5120M-\n43     9G 0B\n44     9G 0B\n45     512K 0B\n47     12G 10G\n"
			local fake = CommandFake.new({
				{ argv = Stall.CENSUS, result = CommandFake.result(census) },
				{ argv = top, result = CommandFake.result(memory) },
				{ argv = Stall.CENSUS, result = CommandFake.result(census) },
				{ argv = top, result = CommandFake.result("", "unavailable") },
				{ argv = Stall.CENSUS, result = CommandFake.result(census) },
				{ argv = Stall.CENSUS, result = CommandFake.result("", "unavailable") },
			})
			local probe = HostLoad.bloatProbe(fake.run)
			local found = assert(probe({ "editor" }))
			expect(#found):toBe(2)
			expect(found[1].pid):toBe(47)
			expect(found[2]):toEqual({
				pid = 42,
				name = "editor",
				ageSeconds = 230400,
				cpuPercent = 18,
				footprintMiB = 8192,
				compressedMiB = 5120,
			})
			expect(HostLoad.describeBloat(found[2])):toBe(
				"editor pid 42 (8.0 GiB footprint, 5.0 GiB compressed, 18.0% CPU, up 64.0h)"
			)
			expect(probe({ "editor" })):toBeNil()
			expect(probe({ "absent" })):toEqual({})
			expect(probe({ "editor" })):toBeNil()
			fake.assertDone()
			local footprints = HostLoad.parseFootprints(memory)
			expect(footprints[45]):toEqual({ footprintMiB = 0.5, compressedMiB = 0 })
			local strict = HostLoad.bloated(Stall.census(census), footprints, {
				maxFootprintMiB = 8192,
				maxCpuPercent = 100,
				minAgeSeconds = 0,
			})
			expect(#strict):toBe(3)
		end)

		test.it(
			"handles dynamic macOS swap safely while enforcing fixed swap, memory pressure and explicit limits",
			function()
				expect(HostLoad.overloaded({
					sample = { average = 12, cores = 12 },
					swap = { totalMiB = 16384, usedMiB = 8192, freeMiB = 8192, ratio = 0.5 },
					memoryPressure = 2,
				})):toBeNil()
				expect(HostLoad.overloaded({
					sample = { average = 6, cores = 12 },
					swap = { totalMiB = 29696, usedMiB = 28277, freeMiB = 1419, ratio = 28277 / 29696, dynamic = true },
					memoryPressure = 2,
				})):toBeNil()
				expect(HostLoad.overloaded({
					swap = { totalMiB = 4096, usedMiB = 3600, freeMiB = 496, ratio = 3600 / 4096, dynamic = true },
				})):toBeNil()
				expect(HostLoad.overloaded({
					sample = { average = 6, cores = 12 },
					swap = { totalMiB = 0, usedMiB = 0, freeMiB = 0, ratio = 0 },
				})):toBeNil()
				local loadHit = HostLoad.overloaded({ sample = { average = 24, cores = 12 } })
				expect(loadHit ~= nil and string.find(loadHit, "load 24.00 on 12 cores", 1, true) ~= nil):toBe(true)
				local criticalHit = HostLoad.overloaded({ memoryPressure = 4 })
				expect(
					criticalHit ~= nil and string.find(criticalHit, "memory pressure level 4 exceeds 2", 1, true) ~= nil
				):toBe(true)
				local warnHit = HostLoad.overloaded({ memoryPressure = 2 }, { maxMemoryPressure = 1 })
				expect(warnHit ~= nil and string.find(warnHit, "memory pressure level 2 exceeds 1", 1, true) ~= nil):toBe(
					true
				)
				local usedHit = HostLoad.overloaded({
					swap = { totalMiB = 29696, usedMiB = 28277, freeMiB = 1419, ratio = 28277 / 29696, dynamic = true },
				}, { maxUsedSwapMiB = 24576 })
				expect(usedHit ~= nil and string.find(usedHit, "swap used 28277 MiB exceeds 24576", 1, true) ~= nil):toBe(
					true
				)
				local swapHit = HostLoad.overloaded({
					swap = { totalMiB = 30720, usedMiB = 29696, freeMiB = 1024, ratio = 29696 / 30720 },
				})
				expect(swapHit ~= nil and string.find(swapHit, "swap 97%", 1, true) ~= nil):toBe(true)
				local floorHit = HostLoad.overloaded({
					swap = { totalMiB = 2048, usedMiB = 1536, freeMiB = 512, ratio = 0.75 },
				})
				expect(floorHit ~= nil and string.find(floorHit, "free swap 512 MiB", 1, true) ~= nil):toBe(true)
				expect(HostLoad.overloaded({ sample = { average = 24, cores = 12 } }, { maxLoadRatio = 2.5 })):toBeNil()
			end
		)
	end)
end
