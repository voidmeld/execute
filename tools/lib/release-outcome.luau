--!strict
export type Result = "unproven" | "pass" | "slow" | "refused"
export type Probe = { result: Result, value: number? }
type Row = { release: string, result: Result, value: number? }

local Outcome = {}

local function parse(result: string): Result?
	return if result == "unproven" or result == "pass" or result == "slow" or result == "refused" then result else nil
end

local function decode(bytes: string): { Row }
	local rows: { Row } = {}
	for line in bytes:gmatch("[^\n]+") do
		local release, name, value = line:match("^([^\t]+)\t([^\t]+)\t([^\t]+)$")
		local result = if name then parse(name) else nil
		assert(release and result and (value == "-" or tonumber(value)), "invalid release outcome: " .. line)
		table.insert(rows, { release = release, result = result, value = tonumber(value) })
	end
	return rows
end

function Outcome.classify(value: number, slowAfter: number): Result
	assert(value >= 0 and value < math.huge, "expected a finite measurement")
	return if value > slowAfter then "slow" else "pass"
end

function Outcome.record(bytes: string?, release: string, probe: Probe): string
	assert(release:match("^[^%s]+$"), "expected a release without spaces")
	assert(
		(probe.result ~= "pass" and probe.result ~= "slow") or probe.value ~= nil,
		"supply the measured value of a " .. probe.result .. " release"
	)
	local rows = decode(bytes or "")
	local next: Row = { release = release, result = probe.result, value = probe.value }
	local index = #rows + 1
	for i, row in rows do
		if row.release == release then
			index = i
		end
	end
	if rows[index] == nil or probe.result ~= "unproven" then
		rows[index] = next
	end
	local lines: { string } = {}
	for _, row in rows do
		local value = if row.value then tostring(row.value) else "-"
		table.insert(lines, ("%s\t%s\t%s\n"):format(row.release, row.result, value))
	end
	return table.concat(lines)
end

function Outcome.namesFix(reason: string): boolean
	return reason:lower():find("%f[%w]fix: *%S") ~= nil
end

function Outcome.refusal(bytes: string?, limit: number?, reason: string): string?
	if not limit or Outcome.namesFix(reason) then
		return nil
	end
	assert(limit >= 1 and limit % 1 == 0, "expected a positive whole number of unproven releases")
	local rows = decode(bytes or "")
	local unproven = 0
	for i = #rows, 1, -1 do
		local row = rows[i]
		if row.result == "refused" then
			return "release_outcome_refused:" .. row.release
		elseif row.result ~= "unproven" then
			return nil
		end
		unproven += 1
		if unproven >= limit then
			return ("release_outcome_unproven:%d"):format(unproven)
		end
	end
	return nil
end

return Outcome
