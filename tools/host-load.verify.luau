--!strict
local spec = require("./spec")
local CommandFake = require("../extensions/luau/command-fake")
local HostLoad = require("./lib/host-load")
local Stall = require("./lib/stall-state")

return spec(function(it, expect, describe)
	describe("host load and swap pressure", function()
		it("parses macOS sysctl, Linux meminfo, free swap and memory pressure formats", function()
			local function checkSwap(
				source: string,
				total: number,
				used: number,
				free: number,
				dynamic: boolean,
				minimum: number?
			)
				local swap = HostLoad.parseSwap(source)
				expect(swap ~= nil):toBe(true)
				if swap then
					expect(swap.totalMiB):toBe(total)
					expect(swap.usedMiB):toBe(used)
					expect(swap.freeMiB):toBe(free)
					if minimum then
						expect(swap.ratio > minimum):toBe(true)
					else
						expect(swap.ratio):toBe(0.25)
					end
					expect(swap.dynamic):toBe(dynamic)
				end
			end
			checkSwap(
				"total = 24576.00M  used = 23200.00M  free = 1376.00M  (encrypted)\n",
				24576,
				23200,
				1376,
				true,
				0.94
			)
			checkSwap("total = 16.00G  used = 4.00G  free = 12.00G", 16384, 4096, 12288, true)
			checkSwap("MemTotal: 16000000 kB\nSwapTotal: 4194304 kB\nSwapFree: 3145728 kB\n", 4096, 1024, 3072, false)
			checkSwap("Mem: 32768 12000 20768\nSwap: 8192 2048 6144\n", 8192, 2048, 6144, false)
			expect(HostLoad.parseSwap("unrelated text")):toBeNil()
			expect(HostLoad.parseMemoryPressure("1\n")):toBe(1)
			expect(HostLoad.parseMemoryPressure("2\n")):toBe(2)
			expect(HostLoad.parseMemoryPressure("4\n")):toBe(4)
			expect(HostLoad.parseMemoryPressure("0\n")):toBeNil()
			expect(HostLoad.parseMemoryPressure("warn\n")):toBeNil()
		end)

		it("probes load, swap and memory pressure through injected command runners", function()
			local function step(argv: { string }, output: string, failure: string?): CommandFake.Step
				return { argv = argv, result = CommandFake.result(output, failure) }
			end
			local fake = CommandFake.new({
				step({ "getconf", "_NPROCESSORS_ONLN" }, "12\n"),
				step({ "uptime" }, "10:00 up 2 days, load averages: 14.40 12.00 10.00\n"),
				step({ "sysctl", "-n", "vm.swapusage" }, "total = 20480.00M  used = 10240.00M  free = 10240.00M\n"),
				step({ "sysctl", "-n", "vm.swapusage" }, "", "sysctl unavailable"),
				step({ "sysctl", "-n", "kern.memorystatus_vm_pressure_level" }, "4\n"),
				step({ "sysctl", "-n", "kern.memorystatus_vm_pressure_level" }, "", "sysctl unavailable"),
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

		it("reports old, quiet processes by real footprint, including compressed memory", function()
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

		it(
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
end)
