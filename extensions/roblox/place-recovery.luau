--!strict
local json = require("@std/json")
local Evidence = require("./place-evidence")
local Journal = require("../../tools/lib/release-journal")

export type Attempt = {
	pending: string,
	record: string,
	observation: string,
	bytes: string,
	universeId: string,
	placeId: string,
	root: boolean,
}
export type Host = {
	read: (string) -> string?,
	modified: (string) -> number?,
	key: () -> string?,
	readPlace: (string, string, string) -> unknown,
}

export type Observation = {
	readback: { endpoint: string, place: json.Object },
	reconciliation: {
		attemptedAtEpoch: number,
		attemptSource: string,
		observedUpdateTime: string,
		observedUpdateEpoch: number,
		placeChangedSinceAttempt: boolean,
	},
}

local function inspect(attempt: Attempt, host: Host): (Observation?, string?)
	if host.read(attempt.record) ~= attempt.bytes and host.read(attempt.observation) ~= attempt.bytes then
		return nil, "immutable_binding"
	end
	local attemptedAt = host.modified(attempt.pending)
	if attemptedAt == nil then
		return nil, "attempt_time_unavailable"
	end
	local key = host.key()
	if key == nil or key == "" then
		return nil, "credential_missing"
	end
	local observed, problem = Evidence.readback(host.readPlace, key, attempt.universeId, attempt.placeId, attempt.root)
	if not observed then
		return nil, problem
	end
	local changed, updated = Journal.landedSince(attemptedAt, observed.updateTime)
	if changed == nil or updated == nil or type(observed.updateTime) ~= "string" then
		return nil, "readback_update_time_invalid"
	end
	return {
		readback = { endpoint = Evidence.url(attempt.universeId, attempt.placeId), place = observed },
		reconciliation = {
			attemptedAtEpoch = math.floor(attemptedAt),
			attemptSource = attempt.pending,
			observedUpdateTime = observed.updateTime,
			observedUpdateEpoch = updated,
			placeChangedSinceAttempt = changed,
		},
	},
		nil
end

return { inspect = inspect }
