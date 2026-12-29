--!strict
local Ops = require("./ops-util")
local fs = require("@std/fs")
local Files = require("./ops-files")
local Objectives = require("./lane-objectives")
local Reports = require("./lane-reports")
local PackageSkills = require("./package-skills")
local Rules = require("./lane-rules")
type Policy = Rules.Policy
type Deps = Rules.Deps
type Brief = Rules.Brief
local Owners = require("./lane-owners")
local Capacity = require("./lane-capacity")
local function premise(policy: Policy, repo: string, body: string, started: boolean, deps: Deps): string?
	local rule = policy.premise
	if not rule then
		return nil
	end
	local revision: string? = nil
	for line in body:gmatch("[^\r\n]+") do
		if line:match("^verified:") then
			local named = line:match("^verified: *(%x+) *$")
			if revision or not named or #named < 7 then
				return "use one verified: <commit>"
			end
			revision = named
		end
	end
	if not revision then
		return "name the commit the brief was checked against with verified: <commit>"
	end
	local distance = assert(deps.behind, "supply a behind function for the premise rule")(repo, revision, policy.main)
	if not distance then
		return ("verified commit %s is not on %s"):format(revision, policy.main)
	elseif not started and distance > rule.behind then
		return ("verified commit %s is %d commits behind %s; check the brief again"):format(
			revision,
			distance,
			policy.main
		)
	end
	return nil
end
local MODEL_RULE = "use one model: heavy, model: medium or model: light"
local function parseBrief(
	policy: Policy,
	name: string,
	path: string,
	anchors: () -> { [string]: boolean },
	repo: string,
	deps: Deps,
	started: boolean?
): (Brief?, string?)
	if not name:match(Ops.LANE_NAME) then
		return nil, "invalid lane name"
	end
	local read, bytes = pcall(fs.readFileToString, path)
	if not read then
		return nil, tostring(bytes)
	end
	local body = bytes:gsub("\r\n", "\n")
	local resource, rest = body:match("^" .. policy.resource .. ": *([a-z]+) *\n(.*)$")
	if (resource ~= "yes" and resource ~= "no") or not rest then
		return nil, "first line must be " .. policy.resource .. ": yes|no"
	end
	local cap: number? = nil
	local objective: string? = nil
	local rank: number? = nil
	local weight: string? = nil
	local effort: string? = nil
	local assignment = false
	for line in rest:gmatch("[^\n]+") do
		local limit = line:match("^cap: *(.-) *$")
		local anchor = if policy.objectives then line:match("^objective: *(.-) *$") else nil
		local position = line:match("^rank: *(%d+) *$")
		local model = line:match("^model: *(.-) *$")
		local level = line:match("^effort: *(.-) *$")
		if model then
			if weight or (model ~= "heavy" and model ~= "medium" and model ~= "light") then
				return nil, MODEL_RULE
			end
			weight = model
		elseif level then
			if effort or not level:match("^[%w_%-]+$") then
				return nil, "use one effort: <level> naming a reasoning effort the harness accepts"
			end
			effort = level
		elseif position then
			if rank or tonumber(position) == 0 then
				return nil, "use one rank: <positive number>"
			end
			rank = tonumber(position)
		elseif anchor then
			if objective or not anchors()[anchor] then
				return nil, "use one objective: <anchor> naming an anchor in " .. assert(policy.objectives)
			end
			objective = anchor
		elseif limit then
			local seconds = Rules.api.capSeconds(policy.caps, limit)
			if cap or not seconds then
				return nil, Rules.api.capRule(policy.caps)
			end
			cap = seconds
		elseif line:find("%S") and not (policy.premise and line:match("^verified:")) then
			assignment = true
		end
	end
	if not weight then
		return nil, MODEL_RULE
	end
	if not cap or not assignment then
		return nil, "supply a time cap and a helper assignment"
	end
	local problem = premise(policy, repo, rest, started == true, deps)
	if problem then
		return nil, problem
	end
	local refused = if policy.checkBrief then policy.checkBrief(body, repo) else nil
	if refused then
		return nil, refused
	end
	return {
		name = name,
		brief = path,
		resource = resource == "yes",
		cap = cap,
		objective = objective,
		rank = rank,
		model = weight,
		effort = effort,
	},
		nil
end
local function briefs(
	policy: Policy,
	directory: string,
	known: { [string]: boolean },
	anchors: () -> { [string]: boolean },
	repo: string,
	deps: Deps
): ({ Brief }, { string })
	local pending: { Brief } = {}
	local invalid: { string } = {}
	if fs.exists(directory) then
		for _, entry in fs.listDirectory(directory) do
			local name = entry.name:match("^(.*)%.txt$")
			if not name or entry.type ~= "file" or known[name] ~= nil then
				continue
			end
			local path = directory .. "/" .. entry.name
			local brief, reason = parseBrief(policy, name, path, anchors, repo, deps)
			if brief then
				table.insert(pending, brief)
			else
				local filename = entry.name:gsub("%c", function(char)
					return ("\\x%02x"):format(string.byte(char))
				end)
				table.insert(invalid, "INVALID " .. filename .. ": " .. assert(reason))
			end
		end
	end
	table.sort(invalid)
	return pending, invalid
end
local function helperPrompt(policy: Policy, repo: string, trees: string, root: string, name: string, deps: Deps): string
	local setup = assert(policy.prompt, "prompt not configured")
	assert(name:match(Ops.LANE_NAME), "invalid lane name")
	local markers = assert(Owners.markerDirectory(policy, root), "native claims not configured")
	local file = markers .. "/" .. name .. ".txt"
	assert(fs.exists(file), name .. " is not claimed: claim it first")
	local brief, problem = parseBrief(policy, name, file, function()
		return Objectives.anchors(Files.readFile(repo .. "/" .. (policy.objectives or "")) or "")
	end, repo, deps, true)
	assert(brief, problem)
	local effort = Rules.api.effort(deps.primary.efforts, brief.model, brief.effort)
	local lines = {
		"model: " .. Rules.api.model(deps.primary.models, brief.model) .. (if effort
			then ", effort: " .. effort
			else ""),
		("Load and follow the `%s` skill."):format(setup.skill),
		("Brief: %s (read all of it; cap %s)."):format(file, Rules.span(brief.cap)),
		("Work only in %s/%s on branch %s%s."):format(trees, name, policy.branchPrefix, name),
		if brief.resource
			then ("Assigned %s: the one the brief names."):format(policy.resource)
			else "Headless: use no " .. policy.resource .. ".",
	}
	local body = fs.readFileToString(file)
	local tree = trees .. "/" .. name
	local skills = PackageSkills.prompt(fs, if fs.exists(tree) then tree else repo)
	if skills then
		table.insert(lines, skills)
	end
	local headers: { string } = setup.headers or {}
	for _, header in headers do
		local value = ("\n" .. body):match("\n" .. header .. ": *([^\n]*)")
		if value then
			table.insert(lines, ("%s: %s"):format(header, value))
		end
	end
	table.insert(lines, "Never: " .. setup.never .. (if setup.neverAddition then " " .. setup.neverAddition else ""))
	table.insert(
		lines,
		"Write the report to " .. root .. "/reports/" .. name .. ".txt, starting with " .. Reports.SUMMARY .. "."
	)
	table.insert(lines, "End with that summary block as your final message.")
	return table.concat(lines, "\n")
end
local function admit(policy: Policy, repo: string, file: string, deps: Deps): string?
	local name = file:match("([^/]+)%.txt$")
	if not name then
		return "supply a brief named <lane>.txt"
	end
	local _, problem = parseBrief(policy, name, file, function()
		return Objectives.anchors(Files.readFile(repo .. "/" .. (policy.objectives or "")) or "")
	end, repo, deps)
	if not problem and not Capacity.urgent(file) then
		for _, line in Capacity.blockers(policy, repo .. "/" .. policy.stateDir, deps) do
			deps.print("WARN " .. name .. " held by " .. line)
		end
	end
	local stacked = deps.stacked
	if not problem and stacked then
		local bases = stacked(repo, policy.branchPrefix .. name, policy.main, policy.branchPrefix)
		if #bases > 0 then
			deps.print(
				("WARN %s is based on lane %s, not %s; it cannot land until they do, so restack it onto %s first"):format(
					name,
					table.concat(bases, ", "),
					policy.main,
					policy.main
				)
			)
		end
	end
	return problem
end
return { premise = premise, parseBrief = parseBrief, briefs = briefs, helperPrompt = helperPrompt, admit = admit }
