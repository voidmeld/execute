--!strict
local Command = require("./command-result")
local process = require("@std/process")
local Load = {}
export type Sample = { average: number, cores: number }
export type Probe = () -> Sample?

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

Load.system = Load.probe(process.run)

function Load.high(sample: Sample?): boolean
	return sample ~= nil and sample.average > sample.cores
end

function Load.describe(sample: Sample?): string
	return if sample then ("load %.2f on %d cores"):format(sample.average, sample.cores) else "load unknown"
end

return Load
