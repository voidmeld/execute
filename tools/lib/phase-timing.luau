--!strict
export type Host = { clock: () -> number, log: ((line: string) -> ())? }
export type Phase = { name: string, seconds: number, ok: boolean }
export type Timer = {
	read run: <T...>(name: string, work: () -> T...) -> T...,
	read mark: (name: string, seconds: number, ok: boolean) -> (),
	read rows: () -> { Phase },
	read total: () -> number,
	read slowest: () -> Phase?,
	read summary: () -> string,
}

local PhaseTiming = {}

function PhaseTiming.seconds(value: number): string
	return ("%.1fs"):format(value)
end

function PhaseTiming.share(value: number, total: number): string
	return ("%d%%"):format(if total > 0 then math.floor(value / total * 100 + 0.5) else 0)
end

local function slowestOf(phases: { Phase }): Phase?
	local found: Phase? = nil
	for _, phase in phases do
		if found == nil or phase.seconds > found.seconds then
			found = phase
		end
	end
	return found
end

local function totalOf(phases: { Phase }): number
	local total = 0
	for _, phase in phases do
		total += phase.seconds
	end
	return total
end

function PhaseTiming.format(phases: { Phase }): string
	if #phases == 0 then
		return "no phases timed\n"
	end
	local total = totalOf(phases)
	local slowest = slowestOf(phases)
	local nameWidth, secondsWidth = #"phase", #"seconds"
	for _, phase in phases do
		nameWidth = math.max(nameWidth, #phase.name)
		secondsWidth = math.max(secondsWidth, #PhaseTiming.seconds(phase.seconds))
	end
	secondsWidth = math.max(secondsWidth, #PhaseTiming.seconds(total))
	local layout = "%-" .. nameWidth .. "s  %" .. secondsWidth .. "s  %5s%s\n"
	local lines: { string } = { layout:format("phase", "seconds", "share", "") }
	for _, phase in phases do
		local note = if not phase.ok then "  failed" elseif phase == slowest then "  slowest" else ""
		table.insert(
			lines,
			layout:format(phase.name, PhaseTiming.seconds(phase.seconds), PhaseTiming.share(phase.seconds, total), note)
		)
	end
	table.insert(lines, layout:format("total", PhaseTiming.seconds(total), PhaseTiming.share(total, total), ""))
	return table.concat(lines)
end

function PhaseTiming.new(host: Host): Timer
	local phases: { Phase } = {}
	local function log(line: string)
		if host.log then
			host.log(line)
		end
	end
	local function mark(name: string, seconds: number, ok: boolean)
		assert(name ~= "", "expected a phase name")
		assert(seconds == seconds and seconds < math.huge, "expected a finite phase duration")
		local phase: Phase = { name = name, seconds = math.max(0, seconds), ok = ok }
		table.insert(phases, phase)
		local verb = if ok then "passed" else "failed"
		log(("phase %s %s in %s"):format(name, verb, PhaseTiming.seconds(phase.seconds)))
	end
	local function settle<T...>(name: string, started: number, ok: boolean, ...: T...): T...
		mark(name, host.clock() - started, ok)
		if not ok then
			error((...), 0)
		end
		return ...
	end
	local function run<T...>(name: string, work: () -> T...): T...
		log(("phase %s started"):format(name))
		return settle(name, host.clock(), pcall(work))
	end
	return table.freeze({
		run = run,
		mark = mark,
		rows = function(): { Phase }
			local copy: { Phase } = {}
			for _, phase in phases do
				local row: Phase = { name = phase.name, seconds = phase.seconds, ok = phase.ok }
				table.insert(copy, row)
				table.freeze(row)
			end
			table.freeze(copy)
			return copy
		end,
		total = function(): number
			return totalOf(phases)
		end,
		slowest = function(): Phase?
			return slowestOf(phases)
		end,
		summary = function(): string
			return PhaseTiming.format(phases)
		end,
	})
end

return table.freeze(PhaseTiming)
