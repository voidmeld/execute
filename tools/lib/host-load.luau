--!strict
local Command = require("./command-result")
local Stall = require("./stall-state")
local fs = require("@std/fs")
local process = require("@std/process")
local Load = {}
Load.DEFAULT_MAX_LOAD_RATIO = 1.5
Load.DEFAULT_MAX_SWAP_RATIO = 0.85
Load.DEFAULT_MIN_FREE_SWAP_MIB = 1024
Load.DEFAULT_MAX_MEMORY_PRESSURE = 2
Load.DEFAULT_MAX_IDLE_FOOTPRINT_MIB = 4096
Load.DEFAULT_MAX_IDLE_CPU_PERCENT = 25
Load.DEFAULT_MIN_IDLE_AGE_SECONDS = 3600
export type Sample = { average: number, cores: number }
export type Probe = () -> Sample?
type Capture = ({ string }, process.ProcessRunOptions?) -> process.ProcessResult
export type Swap = { usedMiB: number, totalMiB: number, freeMiB: number, ratio: number, dynamic: boolean? }
export type SwapProbe = () -> Swap?
export type MemoryPressureProbe = () -> number?
export type Pressure = { sample: Sample?, swap: Swap?, memoryPressure: number? }
export type PressureLimits = {
	maxLoadRatio: number?,
	maxSwapRatio: number?,
	minFreeSwapMiB: number?,
	maxUsedSwapMiB: number?,
	maxMemoryPressure: number?,
}
export type Footprint = { footprintMiB: number, compressedMiB: number }
export type Footprints = { [number]: Footprint }
export type FootprintProbe = (pids: { number }) -> Footprints?
export type IdleLimits = { maxFootprintMiB: number?, maxCpuPercent: number?, minAgeSeconds: number? }
export type Bloat = {
	pid: number,
	name: string,
	ageSeconds: number,
	cpuPercent: number,
	footprintMiB: number,
	compressedMiB: number,
}
export type BloatProbe = (names: { string }, limits: IdleLimits?) -> { Bloat }?
local UNIT_TO_MIB: { [string]: number } = { B = 1 / (1024 * 1024), K = 1 / 1024, M = 1, G = 1024, T = 1024 * 1024 }
local SYSCTL_MACOS = "/usr/sbin/sysctl"
local function toMiB(amount: string?, unit: string?): number?
	local value = tonumber(amount or "")
	if not value or value < 0 then
		return nil
	end
	local factor = UNIT_TO_MIB[string.upper(unit or "M")]
	return if factor then value * factor else nil
end
local function sysctlRun(argv: { string }, options: process.ProcessRunOptions?): process.ProcessResult
	if argv[1] == "sysctl" and fs.exists(SYSCTL_MACOS) then
		local resolved = table.clone(argv)
		resolved[1] = SYSCTL_MACOS
		return process.run(resolved, options)
	end
	return process.run(argv, options)
end
local function captured(capture: Capture, argv: { string }, timeout: number?): string?
	local options: process.ProcessRunOptions = { env = { LC_ALL = "C" }, timeout = timeout }
	local ok, result = pcall(capture, argv, options)
	return if ok and Command.passed(result) then result.stdout else nil
end
local function swapOf(usedMiB: number, totalMiB: number, freeMiB: number, dynamic: boolean): Swap
	local ratio = if totalMiB > 0 then usedMiB / totalMiB else 0
	return { usedMiB = usedMiB, totalMiB = totalMiB, freeMiB = freeMiB, ratio = ratio, dynamic = dynamic }
end
function Load.probe(capture: Capture): Probe
	return function(): Sample?
		local counted, count = pcall(capture, { "getconf", "_NPROCESSORS_ONLN" }, nil)
		local options: process.ProcessRunOptions = { env = { LC_ALL = "C" } }
		local sampled, uptime = pcall(capture, { "uptime" }, options)
		if not counted or not sampled then
			return nil
		end
		local cores = tonumber(count.stdout)
		local average = tonumber(uptime.stdout:match("load averages?:%s*([%d.]+)") or "")
		if Command.passed(count) and Command.passed(uptime) and cores and cores > 0 and average then
			return { average = average, cores = cores }
		end
		return nil
	end
end
function Load.parseSwap(output: string): Swap?
	local totalRaw, totalUnit = output:match("total%s*=%s*([%d.]+)%s*([KMGTkmgt])")
	local usedRaw, usedUnit = output:match("used%s*=%s*([%d.]+)%s*([KMGTkmgt])")
	local freeRaw, freeUnit = output:match("free%s*=%s*([%d.]+)%s*([KMGTkmgt])")
	local totalMiB = toMiB(totalRaw, totalUnit)
	local usedMiB = toMiB(usedRaw, usedUnit)
	if totalMiB ~= nil and usedMiB ~= nil then
		return swapOf(usedMiB, totalMiB, toMiB(freeRaw, freeUnit) or math.max(0, totalMiB - usedMiB), true)
	end
	local memTotal = tonumber(output:match("SwapTotal:%s*(%d+)%s*kB") or "")
	local memFree = tonumber(output:match("SwapFree:%s*(%d+)%s*kB") or "")
	if memTotal ~= nil and memFree ~= nil then
		local total = memTotal / 1024
		local free = memFree / 1024
		return swapOf(math.max(0, total - free), total, free, false)
	end
	local freeTotal, freeUsed, freeAvail = output:match("Swap:%s*(%d+)%s+(%d+)%s+(%d+)")
	local ft = tonumber(freeTotal or "")
	local fu = tonumber(freeUsed or "")
	local fa = tonumber(freeAvail or "")
	if ft ~= nil and fu ~= nil and fa ~= nil then
		return swapOf(fu, ft, fa, false)
	end
	return nil
end
function Load.parseMemoryPressure(output: string): number?
	local level = tonumber(output:match("^%s*(%d+)%s*$") or "")
	return if level and level > 0 and level % 1 == 0 then level else nil
end
function Load.swapProbe(capture: Capture): SwapProbe
	return function(): Swap?
		local usage = captured(capture, { "sysctl", "-n", "vm.swapusage" })
		return if usage then Load.parseSwap(usage) else nil
	end
end
function Load.memoryPressureProbe(capture: Capture): MemoryPressureProbe
	return function(): number?
		local level = captured(capture, { "sysctl", "-n", "kern.memorystatus_vm_pressure_level" })
		return if level then Load.parseMemoryPressure(level) else nil
	end
end
function Load.parseFootprints(output: string): Footprints
	local found: Footprints = {}
	for line in output:gmatch("[^\r\n]+") do
		local id, amount, unit, packed, packedUnit =
			line:match("^%s*(%d+)%s+([%d.]+)([BKMGT])[+-]?%s+([%d.]+)([BKMGT])[+-]?%s*$")
		local pid, footprintMiB, compressedMiB = tonumber(id), toMiB(amount, unit), toMiB(packed, packedUnit)
		if pid and footprintMiB and compressedMiB then
			found[pid] = { footprintMiB = footprintMiB, compressedMiB = compressedMiB }
		end
	end
	return found
end
function Load.footprintProbe(capture: Capture): FootprintProbe
	return function(pids: { number }): Footprints?
		if #pids == 0 then
			return {}
		end
		local argv = { "/usr/bin/top", "-l", "1", "-stats", "pid,mem,cmprs" }
		for _, pid in pids do
			table.insert(argv, "-pid")
			table.insert(argv, tostring(pid))
		end
		local listed = captured(capture, argv, 30)
		return if listed then Load.parseFootprints(listed) else nil
	end
end
function Load.bloated(processes: { Stall.Process }, footprints: Footprints, limits: IdleLimits?): { Bloat }
	local chosen: IdleLimits = limits or {}
	local maxFootprintMiB = chosen.maxFootprintMiB or Load.DEFAULT_MAX_IDLE_FOOTPRINT_MIB
	local maxCpuPercent = chosen.maxCpuPercent or Load.DEFAULT_MAX_IDLE_CPU_PERCENT
	local minAgeSeconds = chosen.minAgeSeconds or Load.DEFAULT_MIN_IDLE_AGE_SECONDS
	local found: { Bloat } = {}
	for _, item in processes do
		local memory = footprints[item.pid]
		if
			memory
			and memory.footprintMiB > maxFootprintMiB
			and item.cpuPercent <= maxCpuPercent
			and item.ageSeconds >= minAgeSeconds
		then
			table.insert(found, {
				pid = item.pid,
				name = item.name,
				ageSeconds = item.ageSeconds,
				cpuPercent = item.cpuPercent,
				footprintMiB = memory.footprintMiB,
				compressedMiB = memory.compressedMiB,
			})
		end
	end
	table.sort(found, function(left: Bloat, right: Bloat): boolean
		if left.footprintMiB ~= right.footprintMiB then
			return left.footprintMiB > right.footprintMiB
		end
		return left.pid < right.pid
	end)
	return found
end
function Load.bloatProbe(capture: Capture): BloatProbe
	return function(names: { string }, limits: IdleLimits?): { Bloat }?
		local census = captured(capture, Stall.CENSUS, 30)
		if not census then
			return nil
		end
		local named: { Stall.Process } = {}
		local pids: { number } = {}
		for _, item in Stall.census(census) do
			if table.find(names, item.name) then
				table.insert(named, item)
				table.insert(pids, item.pid)
			end
		end
		local footprints = Load.footprintProbe(capture)(pids)
		return if footprints then Load.bloated(named, footprints, limits) else nil
	end
end

Load.system = Load.probe(process.run)
Load.footprintSystem = Load.footprintProbe(process.run)
Load.bloatSystem = Load.bloatProbe(process.run)
Load.swapSystem = Load.swapProbe(sysctlRun)
Load.memoryPressureSystem = Load.memoryPressureProbe(sysctlRun)
function Load.pressureSystem(): Pressure
	return { sample = Load.system(), swap = Load.swapSystem(), memoryPressure = Load.memoryPressureSystem() }
end
function Load.high(sample: Sample?): boolean
	return sample ~= nil and sample.average > sample.cores
end
function Load.overloaded(pressure: Pressure, limits: PressureLimits?): string?
	local chosen: PressureLimits = limits or {}
	local sample = pressure.sample
	if sample and sample.cores > 0 then
		local maxLoadRatio = chosen.maxLoadRatio or Load.DEFAULT_MAX_LOAD_RATIO
		if sample.average / sample.cores > maxLoadRatio then
			return ("load %.2f on %d cores exceeds %.2fx limit"):format(sample.average, sample.cores, maxLoadRatio)
		end
	end
	local memoryPressure = pressure.memoryPressure
	if memoryPressure ~= nil then
		local maxMemoryPressure = chosen.maxMemoryPressure or Load.DEFAULT_MAX_MEMORY_PRESSURE
		if memoryPressure > maxMemoryPressure then
			return ("memory pressure level %d exceeds %d limit"):format(memoryPressure, maxMemoryPressure)
		end
	end
	local swap = pressure.swap
	if swap and swap.totalMiB > 0 then
		local maxUsedMiB = chosen.maxUsedSwapMiB
		if maxUsedMiB ~= nil and swap.usedMiB > maxUsedMiB then
			return ("swap used %.0f MiB exceeds %.0f MiB limit"):format(swap.usedMiB, maxUsedMiB)
		end
		local fixed = swap.dynamic ~= true
		local maxSwapRatio = chosen.maxSwapRatio or (if fixed then Load.DEFAULT_MAX_SWAP_RATIO else nil)
		if maxSwapRatio ~= nil and swap.ratio > maxSwapRatio then
			return ("swap %.0f%% (%.0f/%.0f MiB) exceeds %.0f%% limit"):format(
				swap.ratio * 100,
				swap.usedMiB,
				swap.totalMiB,
				maxSwapRatio * 100
			)
		end
		local minFreeMiB = chosen.minFreeSwapMiB or (if fixed then Load.DEFAULT_MIN_FREE_SWAP_MIB else nil)
		if minFreeMiB ~= nil and swap.freeMiB < minFreeMiB then
			return ("free swap %.0f MiB below %.0f MiB floor"):format(swap.freeMiB, minFreeMiB)
		end
	end
	return nil
end
function Load.describe(sample: Sample?): string
	return if sample then ("load %.2f on %d cores"):format(sample.average, sample.cores) else "load unknown"
end
function Load.describeSwap(swap: Swap?): string
	if not swap then
		return "swap unknown"
	end
	if swap.totalMiB <= 0 then
		return "swap 0 MiB"
	end
	return ("swap %.0f%% (%.0f/%.0f MiB, %.0f MiB free)"):format(
		swap.ratio * 100,
		swap.usedMiB,
		swap.totalMiB,
		swap.freeMiB
	)
end
function Load.describeMemoryPressure(level: number?): string
	if level == nil then
		return "memory pressure unknown"
	end
	if level == 1 then
		return "memory pressure normal (1)"
	end
	if level == 2 then
		return "memory pressure warn (2)"
	end
	if level >= 4 then
		return ("memory pressure critical (%d)"):format(level)
	end
	return ("memory pressure level %d"):format(level)
end
function Load.describeBloat(item: Bloat): string
	return ("%s pid %d (%.1f GiB footprint, %.1f GiB compressed, %.1f%% CPU, up %.1fh)"):format(
		item.name,
		item.pid,
		item.footprintMiB / 1024,
		item.compressedMiB / 1024,
		item.cpuPercent,
		item.ageSeconds / 3600
	)
end
return Load
