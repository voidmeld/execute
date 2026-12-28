--!strict
local Fields = require("./release-fields")
local json = require("@std/json")
local ReleaseJournal = require("./release-journal")

export type Gate = { name: string, required: boolean }
export type Destination = { name: string, universeId: string?, placeId: string?, channel: string? }
export type Plan = {
	commit: string,
	summary: string,
	ships: { string },
	gates: { Gate },
	destinations: { Destination },
	createdAt: number,
}
export type GateResult = { passed: boolean, detail: string }
export type Results = { [string]: GateResult }

local ReleasePlan = {}

local function blank(value: string): boolean
	return value:match("%S") == nil
end

local function decimal(value: string?): boolean
	return value == nil or Fields.decimal(value)
end

function ReleasePlan.create(plan: Plan): (Plan?, string?)
	if #plan.commit ~= 40 or plan.commit:match("^[0-9a-f]+$") == nil then
		return nil, "release_plan_commit_invalid"
	elseif blank(plan.summary) then
		return nil, "release_plan_summary_missing"
	elseif #plan.ships == 0 then
		return nil, "release_plan_ships_missing"
	elseif plan.createdAt ~= plan.createdAt or plan.createdAt < 0 or plan.createdAt % 1 ~= 0 then
		return nil, "release_plan_created_invalid"
	elseif #plan.destinations == 0 then
		return nil, "release_plan_destinations_missing"
	end
	for _, item in plan.ships do
		if blank(item) then
			return nil, "release_plan_ships_missing"
		end
	end
	local gates: { Gate } = {}
	local gateNames: { [string]: boolean } = {}
	for index, gate in plan.gates do
		if blank(gate.name) then
			return nil, ("release_plan_gate_invalid:%d"):format(index)
		elseif gateNames[gate.name] then
			return nil, "release_plan_gate_duplicate:" .. gate.name
		end
		gateNames[gate.name] = true
		table.insert(gates, { name = gate.name, required = gate.required })
	end
	local destinations: { Destination } = {}
	local destinationNames: { [string]: boolean } = {}
	for index, destination in plan.destinations do
		local name = destination.name
		if blank(name) or (destination.channel ~= nil and blank(destination.channel)) then
			return nil, ("release_plan_destination_invalid:%d"):format(index)
		elseif destinationNames[name] then
			return nil, "release_plan_destination_duplicate:" .. name
		elseif not decimal(destination.universeId) or not decimal(destination.placeId) then
			return nil, "release_plan_destination_id_invalid:" .. name
		end
		destinationNames[name] = true
		table.insert(destinations, table.clone(destination))
	end
	return {
		commit = plan.commit,
		summary = plan.summary,
		ships = table.clone(plan.ships),
		gates = gates,
		destinations = destinations,
		createdAt = plan.createdAt,
	},
		nil
end

local function field(name: string, value: string?): string
	return if value == nil then "" else ("," .. json.serialize(name) .. ":" .. json.serialize(value))
end

function ReleasePlan.encode(plan: Plan): string
	local ships: { string } = {}
	for _, item in plan.ships do
		table.insert(ships, "\n    " .. json.serialize(item))
	end
	local gates: { string } = {}
	for _, gate in plan.gates do
		table.insert(
			gates,
			('\n    {"name":%s,"required":%s}'):format(json.serialize(gate.name), tostring(gate.required))
		)
	end
	local destinations: { string } = {}
	for _, destination in plan.destinations do
		table.insert(
			destinations,
			('\n    {"name":%s%s%s%s}'):format(
				json.serialize(destination.name),
				field("universeId", destination.universeId),
				field("placeId", destination.placeId),
				field("channel", destination.channel)
			)
		)
	end
	return table.concat({
		"{",
		'  "commit":' .. json.serialize(plan.commit) .. ",",
		('  "createdAt":%.0f,'):format(plan.createdAt),
		'  "summary":' .. json.serialize(plan.summary) .. ",",
		'  "ships":[' .. table.concat(ships, ",") .. "\n  ],",
		'  "gates":[' .. table.concat(gates, ",") .. (if #gates > 0 then "\n  ]," else "],"),
		'  "destinations":[' .. table.concat(destinations, ",") .. "\n  ]",
		"}",
		"",
	}, "\n")
end

local function only(object: json.Object, allowed: { [string]: boolean }): boolean
	for key in object do
		if type(key) == "string" and not allowed[key] then
			return false
		end
	end
	return true
end

local function text(value: json.Value): string?
	return if type(value) == "string" then value else nil
end

local PLAN_FIELDS = { commit = true, createdAt = true, summary = true, ships = true, gates = true, destinations = true }
local GATE_FIELDS = { name = true, required = true }
local DESTINATION_FIELDS = { name = true, universeId = true, placeId = true, channel = true }

function ReleasePlan.decode(bytes: string): (Plan?, string?)
	local ok, decoded = pcall(json.deserialize, bytes)
	local document = if ok then json.asObject(decoded) else nil
	if document == nil or not only(document, PLAN_FIELDS) then
		return nil, "release_plan_invalid"
	end
	local commit, summary, createdAt = document.commit, document.summary, document.createdAt
	local shipRows, gateRows = json.asArray(document.ships), json.asArray(document.gates)
	local destinationRows = json.asArray(document.destinations)
	if
		type(commit) ~= "string"
		or type(summary) ~= "string"
		or type(createdAt) ~= "number"
		or shipRows == nil
		or gateRows == nil
		or destinationRows == nil
	then
		return nil, "release_plan_invalid"
	end
	local ships: { string } = {}
	for _, row in shipRows do
		if type(row) ~= "string" then
			return nil, "release_plan_invalid"
		end
		table.insert(ships, row)
	end
	local gates: { Gate } = {}
	for _, row in gateRows do
		local gate = json.asObject(row)
		local name, required = if gate then gate.name else nil, if gate then gate.required else nil
		if gate == nil or not only(gate, GATE_FIELDS) or type(name) ~= "string" or type(required) ~= "boolean" then
			return nil, "release_plan_invalid"
		end
		table.insert(gates, { name = name, required = required })
	end
	local destinations: { Destination } = {}
	for _, row in destinationRows do
		local destination = json.asObject(row)
		local name = if destination then destination.name else nil
		if destination == nil or not only(destination, DESTINATION_FIELDS) or type(name) ~= "string" then
			return nil, "release_plan_invalid"
		end
		for key in DESTINATION_FIELDS do
			if destination[key] ~= nil and type(destination[key]) ~= "string" then
				return nil, "release_plan_invalid"
			end
		end
		table.insert(destinations, {
			name = name,
			universeId = text(destination.universeId),
			placeId = text(destination.placeId),
			channel = text(destination.channel),
		})
	end
	return ReleasePlan.create({
		commit = commit,
		summary = summary,
		ships = ships,
		gates = gates,
		destinations = destinations,
		createdAt = createdAt,
	})
end

function ReleasePlan.write(store: ReleaseJournal.Store, path: string, plan: Plan): string?
	return ReleaseJournal.writeOnceDocument(store, path, ReleasePlan.encode(plan))
end

function ReleasePlan.gate(
	plan: Plan,
	results: Results?,
	name: string,
	passed: boolean,
	detail: string
): (Results, string?)
	local next: Results = if results then table.clone(results) else {}
	for _, gate in plan.gates do
		if gate.name == name then
			next[name] = { passed = passed, detail = detail }
			return next, nil
		end
	end
	return next, "release_plan_gate_unplanned:" .. name
end

function ReleasePlan.problem(plan: Plan, results: Results?, destination: string?): string?
	if destination ~= nil then
		local planned = false
		for _, candidate in plan.destinations do
			planned = planned or candidate.name == destination
		end
		if not planned then
			return "release_plan_destination_unplanned:" .. destination
		end
	end
	for _, gate in plan.gates do
		local result = if results then results[gate.name] else nil
		if gate.required and result == nil then
			return "release_plan_gate_unproven:" .. gate.name
		elseif gate.required and result ~= nil and not result.passed then
			return "release_plan_gate_failed:" .. gate.name
		end
	end
	return nil
end

function ReleasePlan.lines(plan: Plan, results: Results?): { string }
	local lines: { string } = {
		("release plan %s created %.0f"):format(plan.commit:sub(1, 12), plan.createdAt),
		"summary: " .. plan.summary,
	}
	for _, item in plan.ships do
		table.insert(lines, "ships: " .. item)
	end
	for _, gate in plan.gates do
		local result = if results then results[gate.name] else nil
		local state = if result == nil
			then "unproven"
			else (if result.passed then "passed" else "failed") .. (if result.detail ~= ""
				then " (" .. result.detail .. ")"
				else "")
		table.insert(
			lines,
			("gate %s %s: %s"):format(gate.name, if gate.required then "required" else "optional", state)
		)
	end
	for _, destination in plan.destinations do
		local line = "destination " .. destination.name
		if destination.channel then
			line ..= " channel=" .. destination.channel
		end
		if destination.universeId then
			line ..= " universe=" .. destination.universeId
		end
		if destination.placeId then
			line ..= " place=" .. destination.placeId
		end
		table.insert(lines, line)
	end
	return lines
end

return table.freeze(ReleasePlan)
