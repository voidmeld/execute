--!strict
local ReleaseOutcome = require("../../tools/lib/release-outcome")
local PublishTargets = require("./publish-targets")

export type Reading = { ok: boolean, value: number?, detail: string? }
export type Probe = (target: PublishTargets.Target, version: string) -> Reading
export type Host = { clock: () -> number, slowAfter: number?, timeoutSeconds: number? }
export type Outcome = {
	target: string,
	version: string,
	release: string,
	result: ReleaseOutcome.Result,
	value: number?,
	detail: string,
	seconds: number,
}

local PublishSmoke = {}

function PublishSmoke.release(target: string, version: string): string
	assert(target:match("^[^%s@]+$"), "expected a target name without spaces or @")
	assert(version:match("^%S+$"), "expected a published version without spaces")
	return target .. "@" .. version
end

function PublishSmoke.run(target: PublishTargets.Target, version: string, probe: Probe, host: Host): Outcome
	local release = PublishSmoke.release(target.name, version)
	local started = host.clock()
	local ran, reading = pcall(probe, target, version)
	local seconds = math.max(0, host.clock() - started)
	local function outcome(result: ReleaseOutcome.Result, value: number?, detail: string): Outcome
		return {
			target = target.name,
			version = version,
			release = release,
			result = result,
			value = value,
			detail = detail,
			seconds = seconds,
		}
	end
	if not ran then
		return outcome("refused", nil, "publish_smoke_probe_threw:" .. tostring(reading))
	elseif not reading.ok then
		return outcome("refused", reading.value, reading.detail or "publish_smoke_refused")
	elseif host.timeoutSeconds ~= nil and seconds > host.timeoutSeconds then
		return outcome("unproven", nil, ("publish_smoke_timed_out:%ds"):format(host.timeoutSeconds))
	end
	local value = reading.value or seconds
	if value ~= value or value < 0 or value >= math.huge then
		return outcome("unproven", nil, "publish_smoke_value_invalid")
	end
	local result: ReleaseOutcome.Result = if host.slowAfter ~= nil
		then ReleaseOutcome.classify(value, host.slowAfter)
		else "pass"
	return outcome(result, value, reading.detail or "publish_smoke_" .. result)
end

function PublishSmoke.all(
	targets: { PublishTargets.Target },
	versions: { [string]: string },
	probe: Probe,
	host: Host
): { Outcome }
	local outcomes: { Outcome } = {}
	for _, target in targets do
		local version = assert(versions[target.name], "supply the published version of " .. target.name)
		table.insert(outcomes, PublishSmoke.run(target, version, probe, host))
	end
	return outcomes
end

function PublishSmoke.record(bytes: string?, outcome: Outcome): string
	return ReleaseOutcome.record(bytes, outcome.release, { result = outcome.result, value = outcome.value })
end

function PublishSmoke.refusal(bytes: string?, targets: { string }, limit: number?, reason: string): string?
	for _, target in targets do
		local prefix = PublishSmoke.release(target, "0"):sub(1, -2)
		local own: { string } = {}
		for line in (bytes or ""):gmatch("[^\n]+") do
			if line:sub(1, #prefix) == prefix then
				table.insert(own, line .. "\n")
			end
		end
		local refusal = ReleaseOutcome.refusal(table.concat(own), limit, reason)
		if refusal then
			return refusal
		end
	end
	return nil
end

return table.freeze(PublishSmoke)
