--!strict
local json = require("@std/json")
local PlaceJobs = require("./place-jobs")

export type Target = { name: string, universeId: string, placeId: string, version: string, commit: string? }
export type Verdict = {
	target: string,
	passed: boolean,
	detail: string,
	version: number?,
	commit: string?,
	source: "stored" | "fresh",
}
export type Clock = { now: () -> number, sleep: (seconds: number) -> () }
export type Quota = { seconds: number, delay: number, maxDelay: number }
export type Group = { id: string, paths: { string } }
export type Report = { passed: number, total: number }
export type Groups = { passed: { string }, failed: { string }, unavailable: { string } }

local CloudSelfTest = {}

function CloudSelfTest.code(template: string, values: { [string]: string | number }): string
	local used: { [string]: boolean } = {}
	local code = template:gsub("{{([%w_]+)}}", function(name: string): string
		local value = values[name]
		assert(value ~= nil, "supply the self-test value " .. name)
		used[name] = true
		return if type(value) == "number" then ("%.17g"):format(value) else ("%q"):format(value)
	end)
	for name in values do
		assert(used[name], "the self-test template does not use " .. name)
	end
	return code
end

function CloudSelfTest.decode(target: Target, marker: string, results: { unknown }): Verdict
	assert(marker ~= "", "expected a self-test marker")
	local first = results[1]
	local parsed, value: json.Value = false, nil
	if type(first) == "string" then
		parsed, value = pcall(json.deserialize, first)
	end
	local row = if parsed then json.asObject(value) else nil
	local version = if row and type(row.placeVersion) == "number" then row.placeVersion else nil
	local commit = if row and type(row.commit) == "string" then row.commit else nil
	local function verdict(passed: boolean, detail: string): Verdict
		return {
			target = target.name,
			passed = passed,
			detail = detail,
			version = version,
			commit = commit,
			source = "fresh",
		}
	end
	if row == nil then
		return verdict(false, "self_test_result_missing")
	elseif row.booted ~= true then
		return verdict(false, "self_test_boot_failed:" .. tostring(row.refusal))
	elseif version == nil or version ~= tonumber(target.version) then
		return verdict(false, "self_test_version_mismatch:" .. tostring(row.placeVersion))
	elseif target.commit ~= nil and commit ~= target.commit then
		return verdict(false, "self_test_commit_mismatch:" .. tostring(commit))
	end
	local found = ""
	for _, entry in json.asArray(row.lines) or {} do
		if type(entry) ~= "string" or string.sub(entry, 1, #marker) ~= marker then
			continue
		elseif string.find(entry, "|ok=true|", 1, true) or string.find(entry, "|ok=false|", 1, true) then
			found = entry
		end
	end
	if found == "" then
		return verdict(false, "self_test_silent")
	end
	return verdict(found:find("|ok=true|", 1, true) ~= nil, found)
end

function CloudSelfTest.resolve(stored: Verdict?, fresh: () -> Verdict): Verdict
	if stored ~= nil and stored.passed then
		local reused = table.clone(stored)
		reused.source = "stored"
		return reused
	end
	local verdict = table.clone(fresh())
	verdict.source = "fresh"
	return verdict
end

function CloudSelfTest.all(targets: { Target }, limit: number, boot: (Target) -> Verdict): { Verdict }
	local verdicts: { Verdict } = {}
	for index, job in PlaceJobs.run(targets, limit, boot) do
		verdicts[index] = if job.ok
			then job.value
			else {
				target = targets[index].name,
				passed = false,
				detail = "self_test_threw:" .. job.reason,
				source = "fresh",
			}
	end
	return verdicts
end

function CloudSelfTest.unproven(verdicts: { Verdict }): string?
	if #verdicts == 0 then
		return "self_test_targets_missing"
	end
	for _, verdict in verdicts do
		if not verdict.passed then
			return "self_test_unproven:" .. verdict.target .. ":" .. verdict.detail
		end
	end
	return nil
end

function CloudSelfTest.line(verdict: Verdict): string
	return ("%s %s version=%s source=%s %s"):format(
		verdict.target,
		if verdict.passed then "pass" else "fail",
		if verdict.version then ("%.0f"):format(verdict.version) else "unknown",
		verdict.source,
		verdict.detail
	)
end

function CloudSelfTest.submit<T>(send: (seconds: number) -> T, busy: (T) -> boolean, quota: Quota, clock: Clock): T?
	assert(quota.seconds > 0 and quota.delay > 0 and quota.maxDelay >= quota.delay, "invalid submission quota")
	local deadline = clock.now() + quota.seconds
	local delay = quota.delay
	local last: T? = nil
	while clock.now() < deadline do
		local answer = send(deadline - clock.now())
		if not busy(answer) then
			return answer
		end
		last = answer
		if clock.now() + delay >= deadline then
			break
		end
		clock.sleep(delay)
		delay = math.min(quota.maxDelay, delay * 2)
	end
	return last
end

function CloudSelfTest.groups(
	groups: { Group },
	limit: number,
	remote: (Group) -> Report?,
	fallback: ((Group) -> Report?)?
): Groups
	local result: Groups = { passed = {}, failed = {}, unavailable = {} }
	local function settle(group: Group, report: Report?): boolean
		if report == nil then
			return false
		end
		local counted = report.total > 0 and report.passed >= 0 and report.passed <= report.total
		local rows = if counted and report.passed == report.total then result.passed else result.failed
		table.move(group.paths, 1, #group.paths, #rows + 1, rows)
		return true
	end
	local missing: { Group } = {}
	for index, job in PlaceJobs.run(groups, limit, remote) do
		if not settle(groups[index], if job.ok then job.value else nil) then
			table.insert(missing, groups[index])
		end
	end
	for _, group in missing do
		local ran, report = false, nil
		if fallback then
			ran, report = pcall(fallback, group)
		end
		if not ran or not settle(group, report) then
			table.move(group.paths, 1, #group.paths, #result.unavailable + 1, result.unavailable)
		end
	end
	return result
end

return table.freeze(CloudSelfTest)
