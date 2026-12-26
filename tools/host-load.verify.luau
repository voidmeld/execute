--!strict
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local CommandFake = require("../extensions/luau/command-fake")
local HostLoad = require("./lib/host-load")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect

	test.describe("host load and swap pressure", function()
		test.it("parses macOS sysctl, Linux meminfo and free swap formats", function()
			local mac = HostLoad.parseSwap("total = 24576.00M  used = 23200.00M  free = 1376.00M  (encrypted)\n")
			expect(mac ~= nil):toBe(true)
			if mac then
				expect(mac.totalMiB):toBe(24576)
				expect(mac.usedMiB):toBe(23200)
				expect(mac.freeMiB):toBe(1376)
				expect(mac.ratio > 0.94):toBe(true)
			end
			local gib = HostLoad.parseSwap("total = 16.00G  used = 4.00G  free = 12.00G")
			expect(gib ~= nil):toBe(true)
			if gib then
				expect(gib.totalMiB):toBe(16384)
				expect(gib.usedMiB):toBe(4096)
				expect(gib.ratio):toBe(0.25)
			end
			local linux = HostLoad.parseSwap("MemTotal: 16000000 kB\nSwapTotal: 4194304 kB\nSwapFree: 3145728 kB\n")
			expect(linux ~= nil):toBe(true)
			if linux then
				expect(linux.totalMiB):toBe(4096)
				expect(linux.usedMiB):toBe(1024)
				expect(linux.freeMiB):toBe(3072)
				expect(linux.ratio):toBe(0.25)
			end
			local freeCmd = HostLoad.parseSwap("Mem: 32768 12000 20768\nSwap: 8192 2048 6144\n")
			expect(freeCmd ~= nil):toBe(true)
			if freeCmd then
				expect(freeCmd.totalMiB):toBe(8192)
				expect(freeCmd.usedMiB):toBe(2048)
				expect(freeCmd.freeMiB):toBe(6144)
			end
			expect(HostLoad.parseSwap("unrelated text")):toBeNil()
		end)

		test.it("probes load and swap through injected command runners", function()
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
			})
			local sample = HostLoad.probe(fake.run)()
			expect(sample):toEqual({ average = 14.4, cores = 12 })
			expect(HostLoad.high(sample)):toBe(true)
			expect(HostLoad.describe(sample)):toBe("load 14.40 on 12 cores")
			expect(HostLoad.describe(nil)):toBe("load unknown")
			local swap = HostLoad.swapProbe(fake.run)()
			expect(swap):toEqual({ totalMiB = 20480, usedMiB = 10240, freeMiB = 10240, ratio = 0.5 })
			expect(HostLoad.describeSwap(swap)):toBe("swap 50% (10240/20480 MiB, 10240 MiB free)")
			expect(HostLoad.describeSwap({ totalMiB = 0, usedMiB = 0, freeMiB = 0, ratio = 0 })):toBe("swap 0 MiB")
			expect(HostLoad.describeSwap(nil)):toBe("swap unknown")
			expect(HostLoad.swapProbe(fake.run)()):toBeNil()
			fake.assertDone()
		end)

		test.it(
			"flags load ratio, swap ratio and free swap floor breaches while allowing healthy or zero-swap hosts",
			function()
				expect(HostLoad.overloaded({
					sample = { average = 12, cores = 12 },
					swap = { totalMiB = 16384, usedMiB = 8192, freeMiB = 8192, ratio = 0.5 },
				})):toBeNil()
				expect(HostLoad.overloaded({
					sample = { average = 6, cores = 12 },
					swap = { totalMiB = 0, usedMiB = 0, freeMiB = 0, ratio = 0 },
				})):toBeNil()
				local loadHit = HostLoad.overloaded({ sample = { average = 24, cores = 12 } })
				expect(loadHit ~= nil and string.find(loadHit, "load 24.00 on 12 cores", 1, true) ~= nil):toBe(true)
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
