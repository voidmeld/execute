--!strict
export type Check = { name: string, ok: boolean, detail: string }
export type Verdict = { state: string, ok: boolean, target: string, version: string, commit: string, checks: { Check } }
export type Release = { target: string, version: string, commit: string }

return function(release: Release, verdict: Verdict?, required: { string }): string?
	if verdict == nil then
		return "verdict_invalid"
	elseif verdict.state ~= "done" then
		return "verdict_running"
	elseif
		verdict.target ~= release.target
		or verdict.version ~= release.version
		or verdict.commit ~= release.commit
	then
		return "verdict_unbound"
	end
	local seen: { [string]: boolean } = {}
	for _, check in verdict.checks do
		if not check.ok then
			return "verdict_failed:" .. check.name .. ":" .. check.detail
		end
		seen[check.name] = true
	end
	for _, name in required do
		if not seen[name] then
			return "verdict_check_missing:" .. name
		end
	end
	return if verdict.ok then nil else "verdict_failed"
end
