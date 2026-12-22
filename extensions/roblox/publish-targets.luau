--!strict
local Command = require("../../tools/lib/command-result")

export type Row = { name: string, universeId: string, placeId: string, project: string, output: string? }
export type Target = { name: string, universeId: string, placeId: string, project: string, output: string }
export type CommandResult = {
	exitcode: number,
	stdout: string,
	stderr: string,
	read ok: boolean?,
	read signal: string?,
	read timedOut: boolean?,
}
export type Build = { target: Target, ok: boolean, detail: string }
export type Publication = { target: Target, status: string, reason: string, version: string? }

local PublishTargets = {}

local function decimal(value: string): boolean
	return value:match("^[1-9]%d*$") ~= nil
end

function PublishTargets.matrix(rows: { Row }): ({ Target }?, string?)
	if #rows == 0 then
		return nil, "publish_targets_empty"
	end
	local targets: { Target } = {}
	local names: { [string]: boolean } = {}
	local places: { [string]: boolean } = {}
	local outputs: { [string]: boolean } = {}
	for index, row in rows do
		local name = row.name
		if name:match("^[%w][%w_%-]*$") == nil then
			return nil, ("publish_target_name_invalid:%d"):format(index)
		elseif names[name] then
			return nil, "publish_target_name_duplicate:" .. name
		elseif not decimal(row.universeId) then
			return nil, "publish_target_universe_invalid:" .. name
		elseif not decimal(row.placeId) then
			return nil, "publish_target_place_invalid:" .. name
		end
		local place = row.universeId .. "/" .. row.placeId
		local output = row.output or ("build/" .. name .. ".rbxl")
		if places[place] then
			return nil, "publish_target_place_duplicate:" .. name
		elseif row.project == "" then
			return nil, "publish_target_project_missing:" .. name
		elseif output == "" then
			return nil, "publish_target_output_missing:" .. name
		elseif row.project:sub(1, 1) == "-" then
			return nil, "publish_target_project_invalid:" .. name
		elseif output:sub(1, 1) == "-" then
			return nil, "publish_target_output_invalid:" .. name
		elseif outputs[output] then
			return nil, "publish_target_output_duplicate:" .. name
		end
		names[name] = true
		places[place] = true
		outputs[output] = true
		table.insert(targets, {
			name = name,
			universeId = row.universeId,
			placeId = row.placeId,
			project = row.project,
			output = output,
		})
	end
	return targets, nil
end

function PublishTargets.select(targets: { Target }, names: { string }): ({ Target }?, string?)
	local known: { [string]: boolean } = {}
	for _, target in targets do
		known[target.name] = true
	end
	local wanted: { [string]: boolean } = {}
	for _, name in names do
		if not known[name] then
			return nil, "publish_target_unknown:" .. name
		end
		wanted[name] = true
	end
	local selected: { Target } = {}
	for _, target in targets do
		if wanted[target.name] then
			table.insert(selected, target)
		end
	end
	if #selected == 0 then
		return nil, "publish_targets_empty"
	end
	return selected, nil
end

function PublishTargets.buildCommand(target: Target): { string }
	return { "rojo", "build", target.project, "--output", target.output }
end

local function lastLine(text: string): string?
	local found: string? = nil
	for line in text:gmatch("[^\r\n]+") do
		if line:match("%S") then
			found = line
		end
	end
	return found
end

function PublishTargets.build(targets: { Target }, run: (command: { string }) -> CommandResult): { Build }
	local builds: { Build } = {}
	for _, target in targets do
		local ran, result = pcall(run, PublishTargets.buildCommand(target))
		local build: Build
		if not ran then
			build = { target = target, ok = false, detail = "build_threw:" .. tostring(result) }
		elseif not Command.passed(result) then
			local detail = lastLine(result.stderr) or lastLine(result.stdout) or "no output"
			build = { target = target, ok = false, detail = ("build_exit_%d:%s"):format(Command.code(result), detail) }
		else
			build = { target = target, ok = true, detail = "built " .. target.output }
		end
		table.insert(builds, build)
	end
	return builds
end

function PublishTargets.each(
	targets: { Target },
	publish: (target: Target) -> (string, string, string?)
): { Publication }
	local rows: { Publication } = {}
	local stopped = false
	for _, target in targets do
		if stopped then
			local skipped: Publication =
				{ target = target, status = "SKIPPED", reason = "publish_target_not_attempted", version = nil }
			table.insert(rows, skipped)
			continue
		end
		local ran, status, reason, version = pcall(publish, target)
		local row: Publication = if ran
			then { target = target, status = status, reason = reason, version = version }
			else {
				target = target,
				status = "AMBIGUOUS",
				reason = "publish_target_threw:" .. tostring(status),
				version = nil,
			}
		stopped = row.status ~= "PUBLISHED"
		table.insert(rows, row)
	end
	return rows
end

function PublishTargets.settled(rows: { Publication }): Publication?
	for _, row in rows do
		if row.status ~= "PUBLISHED" then
			return row
		end
	end
	return nil
end

return table.freeze(PublishTargets)
