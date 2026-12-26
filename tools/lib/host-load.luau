--!strict
local Command = require("./command-result")
local process = require("@std/process")
local Load = {}
Load.DEFAULT_MAX_LOAD_RATIO = 1.5
Load.DEFAULT_MAX_SWAP_RATIO = 0.85
Load.DEFAULT_MIN_FREE_SWAP_MIB = 1024

export type Sample = { average: number, cores: number }
export type Probe = () -> Sample?
export type Swap = { usedMiB: number, totalMiB: number, freeMiB: number, ratio: number }
export type SwapProbe = () -> Swap?
export type Pressure = { sample: Sample?, swap: Swap? }
export type PressureLimits = { maxLoadRatio: number?, maxSwapRatio: number?, minFreeSwapMiB: number? }

local UNIT_TO_MIB: { [string]: number } = {
	K = 1 / 1024,
	M = 1,
	G = 1024,
	T = 1024 * 1024,
}

local function toMiB(amount: string?, unit: string?): number?
	local value = tonumber(amount or "")
	if not value or value < 0 then
		return nil
	end
	local factor = UNIT_TO_MIB[string.upper(unit or "M")]
	return if factor then value * factor else nil
end

function Load.probe(capture: ({ string }, process.ProcessRunOptions?) -> process.ProcessResult): Probe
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
		local freeMiB = toMiB(freeRaw, freeUnit) or math.max(0, totalMiB - usedMiB)
		local ratio = if totalMiB > 0 then usedMiB / totalMiB else 0
		return { usedMiB = usedMiB, totalMiB = totalMiB, freeMiB = freeMiB, ratio = ratio }
	end
	local memTotal = tonumber(output:match("SwapTotal:%s*(%d+)%s*kB") or "")
	local memFree = tonumber(output:match("SwapFree:%s*(%d+)%s*kB") or "")
	if memTotal ~= nil and memFree ~= nil then
		local total = memTotal / 1024
		local free = memFree / 1024
		local used = math.max(0, total - free)
		local ratio = if total > 0 then used / total else 0
		return { usedMiB = used, totalMiB = total, freeMiB = free, ratio = ratio }
	end
	local freeTotal, freeUsed, freeAvail = output:match("Swap:%s*(%d+)%s+(%d+)%s+(%d+)")
	local ft = tonumber(freeTotal or "")
	local fu = tonumber(freeUsed or "")
	local fa = tonumber(freeAvail or "")
	if ft ~= nil and fu ~= nil and fa ~= nil then
		local ratio = if ft > 0 then fu / ft else 0
		return { usedMiB = fu, totalMiB = ft, freeMiB = fa, ratio = ratio }
	end
	return nil
end

function Load.swapProbe(capture: ({ string }, process.ProcessRunOptions?) -> process.ProcessResult): SwapProbe
	return function(): Swap?
		local options: process.ProcessRunOptions = { env = { LC_ALL = "C" } }
		local ok, result = pcall(capture, { "sysctl", "-n", "vm.swapusage" }, options)
		if not ok or not Command.passed(result) then
			return nil
		end
		return Load.parseSwap(result.stdout)
	end
end

Load.system = Load.probe(process.run)
Load.swapSystem = Load.swapProbe(process.run)

function Load.high(sample: Sample?): boolean
	return sample ~= nil and sample.average > sample.cores
end

function Load.overloaded(pressure: Pressure, limits: PressureLimits?): string?
	local sample = pressure.sample
	if sample and sample.cores > 0 then
		local maxLoadRatio = if limits and limits.maxLoadRatio ~= nil
			then limits.maxLoadRatio
			else Load.DEFAULT_MAX_LOAD_RATIO
		if sample.average / sample.cores > maxLoadRatio then
			return ("load %.2f on %d cores exceeds %.2fx limit"):format(sample.average, sample.cores, maxLoadRatio)
		end
	end
	local swap = pressure.swap
	if swap and swap.totalMiB > 0 then
		local maxSwapRatio = if limits and limits.maxSwapRatio ~= nil
			then limits.maxSwapRatio
			else Load.DEFAULT_MAX_SWAP_RATIO
		if swap.ratio > maxSwapRatio then
			return ("swap %.0f%% (%.0f/%.0f MiB) exceeds %.0f%% limit"):format(
				swap.ratio * 100,
				swap.usedMiB,
				swap.totalMiB,
				maxSwapRatio * 100
			)
		end
		local minFreeMiB = if limits and limits.minFreeSwapMiB ~= nil
			then limits.minFreeSwapMiB
			else Load.DEFAULT_MIN_FREE_SWAP_MIB
		if swap.freeMiB < minFreeMiB then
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

return Load
