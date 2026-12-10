--!strict
local json = require("@std/json")
local Quota = require("./lane-quota")

export type Post = (url: string, headers: { [string]: string }, body: string) -> (number, string)
export type Deps = {
	readFile: (path: string) -> string?,
	listDirectory: (path: string) -> { string },
	post: Post,
	now: () -> number,
	sleep: (seconds: number) -> (),
}
export type Connection = { address: string, token: string, post: Post, catalog: json.Object }
export type Outcome = "done" | "blocked" | "failed" | "timeout"
export type Step = { kind: string, status: string, response: string?, calls: boolean }
export type Request = {
	workspaces: { string },
	prompt: string,
	model: string,
	title: string,
	timeout: number?,
	poll: number,
}
export type Result = { conversation: string, outcome: Outcome, report: string }
export type Models = { heavy: string, medium: string, light: string }
export type Efforts = { heavy: string?, medium: string?, light: string? }
export type Harness = {
	engine: string,
	command: string?,
	models: Models,
	efforts: Efforts?,
	args: (string, string, string, string?) -> { string },
	reportOnStdout: boolean,
	promptFlag: string?,
	exhaustedUntil: (string, number) -> number?,
}
export type HarnessOptions = {
	script: string,
	command: string?,
	models: Models?,
	extra: ((tree: string) -> { string })?,
}

local Antigravity = {}

Antigravity.MODELS = table.freeze({
	heavy = "gemini-4-neon-xhigh",
	medium = "gemini-4-hydrogen-tiered-high",
	light = "gemini-3.5-flash-lite",
})
local TIERS: { [string]: string } = { flash_lite = "flashLite", flash = "flash", pro = "pro" }
Antigravity.EXHAUSTED = "antigravity quota exhausted"

local SERVER = "exa.language_server_pb.LanguageServerService/"
local CONVERSATIONS = "product.v1.ConversationService/"
local EMPTY: json.Object = json.object({})
local USER_INPUT = "CORTEX_STEP_TYPE_USER_INPUT"
local PLANNER = "CORTEX_STEP_TYPE_PLANNER_RESPONSE"
local ACTIVE: { [string]: boolean } = {
	CORTEX_STEP_STATUS_RUNNING = true,
	CORTEX_STEP_STATUS_GENERATING = true,
	CORTEX_STEP_STATUS_PENDING = true,
	CORTEX_STEP_STATUS_QUEUED = true,
}
local ENDED: { [string]: boolean } = {
	CORTEX_STEP_STATUS_ERROR = true,
	CORTEX_STEP_STATUS_CANCELED = true,
	CORTEX_STEP_STATUS_HALTED = true,
	CORTEX_STEP_STATUS_INTERRUPTED = true,
}
local FINAL: { [string]: boolean } = {
	CORTEX_STEP_STATUS_DONE = true,
	CORTEX_STEP_STATUS_ERROR = true,
	CORTEX_STEP_STATUS_CANCELED = true,
	CORTEX_STEP_STATUS_HALTED = true,
	CORTEX_STEP_STATUS_INTERRUPTED = true,
	CORTEX_STEP_STATUS_CLEARED = true,
}

local function mask(text: string, token: string): string
	if token == "" then
		return text
	end
	local parts = {}
	local cursor = 1
	while true do
		local first, last = string.find(text, token, cursor, true)
		if not first or not last then
			break
		end
		table.insert(parts, string.sub(text, cursor, first - 1))
		table.insert(parts, "<redacted>")
		cursor = last + 1
	end
	table.insert(parts, string.sub(text, cursor))
	return table.concat(parts)
end

function Antigravity.fileUri(path: string): string
	assert(string.sub(path, 1, 1) == "/", "expected an absolute workspace path: " .. path)
	local trimmed = if #path > 1 then string.gsub(path, "/+$", "") else path
	local encoded = string.gsub(trimmed, "[^%w%-%._~/]", function(character: string): string
		return string.format("%%%02X", string.byte(character))
	end)
	return "file://" .. encoded
end

function Antigravity.call(connection: Connection, method: string, body: json.Object): (json.Object?, string?)
	local product = string.sub(method, 1, #CONVERSATIONS) == CONVERSATIONS
	local headers = {
		["Content-Type"] = "application/json",
		["Connect-Protocol-Version"] = "1",
		[if product then "x-antigravity-csrf-token" else "x-codeium-csrf-token"] = connection.token,
	}
	local status, text = connection.post(`http://{connection.address}/{method}`, headers, json.serialize(body))
	local name = string.match(method, "([^/]+)$") or method
	if status ~= 200 then
		local detail = mask(string.sub(text, 1, 300), connection.token)
		return nil,
			if status == 0
				then `{name} could not reach the language server: {detail}`
				else `{name} returned HTTP {status}: {detail}`
	end
	local ok, decoded = pcall(json.deserialize, text)
	local object = if ok and type(decoded) == "table" then json.asObject(decoded) else nil
	if not object then
		return nil, `{name} returned a body that is not a JSON object`
	end
	return object, nil
end

local function hubFiles(daemon: string, deps: Deps): { string }
	local names = {}
	for _, name in deps.listDirectory(daemon) do
		if string.match(name, "^hub_%d+%.json$") then
			table.insert(names, daemon .. "/" .. name)
		end
	end
	table.sort(names)
	return names
end

function Antigravity.connect(home: string, deps: Deps): (Connection?, string?)
	local daemon = home .. "/.gemini/antigravity/daemon"
	local reasons = {}
	for _, file in hubFiles(daemon, deps) do
		local text = deps.readFile(file)
		local ok, decoded = pcall(json.deserialize, text or "")
		local hub = if ok and type(decoded) == "table" then json.asObject(decoded) else nil
		local port, token = hub and hub.httpPort, hub and hub.csrfToken
		if type(port) ~= "number" or type(token) ~= "string" or token == "" then
			table.insert(reasons, file .. " has no httpPort and csrfToken")
			continue
		end
		local address = ("127.0.0.1:%d"):format(port)
		local connection: Connection = { address = address, token = token, post = deps.post, catalog = {} }
		local models, problem = Antigravity.call(connection, SERVER .. "GetAvailableModels", json.object({}))
		local catalog = models and json.asObject(models.response)
		if catalog then
			connection.catalog = catalog
			return connection, nil
		end
		table.insert(reasons, problem or (address .. " returned no model catalog"))
	end
	if #reasons == 0 then
		table.insert(reasons, "no language server hub file in " .. daemon)
	end
	return nil, "Antigravity is not running; start the app and sign in (" .. table.concat(reasons, "; ") .. ")"
end

local function strings(value: json.Value): { string }
	local list = {}
	for _, item in json.asArray(value) or {} do
		if type(item) == "string" then
			table.insert(list, item)
		end
	end
	return list
end

function Antigravity.resolveModel(catalog: json.Object, name: string): (string?, string?)
	if string.match(name, "^MODEL_[%w_]+$") then
		return name, nil
	end
	local models = json.asObject(catalog.models) or EMPTY
	local tier = TIERS[name]
	local candidates = if tier then strings((json.asObject(catalog.tieredModelIds) or EMPTY)[tier]) else { name }
	for _, id in candidates do
		local entry = json.asObject(models[id])
		local enum = entry and entry.model
		if entry and type(enum) == "string" then
			local quota = json.asObject(entry.quotaInfo)
			if quota and quota.remainingFraction == 0 then
				local reset = quota.resetTime
				return nil,
					`{Antigravity.EXHAUSTED} for {id}`
						.. (if type(reset) == "string" then `; resets at {reset}` else "")
			end
			return enum, nil
		end
	end
	local offered = {}
	for id in models do
		if type(id) ~= "string" then
			continue
		end
		table.insert(offered, id)
	end
	table.sort(offered)
	return nil, `model {name} is not offered; use flash_lite, flash, pro or one of: {table.concat(offered, ", ")}`
end

function Antigravity.step(value: json.Value): Step
	local object = json.asObject(value) or EMPTY
	local planner = json.asObject(object.plannerResponse)
	local response: string? = nil
	local calls = false
	if planner then
		local text = planner.modifiedResponse
		if type(text) ~= "string" or text == "" then
			text = planner.response
		end
		response = if type(text) == "string" and text ~= "" then text else nil
		calls = #(json.asArray(planner.toolCalls) or {}) > 0
	end
	local kind, status = object.type, object.status
	return {
		kind = if type(kind) == "string" then kind else "",
		status = if type(status) == "string" then status else "",
		response = response,
		calls = calls,
	}
end

local function lastResponse(steps: { Step }): string?
	for index = #steps, 1, -1 do
		local response = steps[index].response
		if steps[index].kind == PLANNER and response then
			return response
		end
	end
	return nil
end

function Antigravity.verdict(steps: { Step }, runState: string, helpers: number): (Outcome?, string)
	local start = 0
	for index, step in steps do
		if step.kind == USER_INPUT then
			start = index
		end
	end
	local after = { table.unpack(steps, start + 1) }
	local active = false
	for _, step in after do
		if step.status == "CORTEX_STEP_STATUS_WAITING" then
			return "blocked", `a {step.kind} step waits for a decision in the Antigravity app`
		end
		active = active or ACTIVE[step.status] == true
	end
	if runState ~= "RUN_STATE_IDLE" or #after == 0 or active then
		return nil, "running"
	end
	if helpers > 0 then
		return nil, `waiting for {helpers} subagent conversation(s)`
	end
	local last = after[#after]
	if last.kind == PLANNER and last.status == "CORTEX_STEP_STATUS_DONE" and last.response and not last.calls then
		return "done", last.response
	end
	if ENDED[last.status] then
		return "failed", `the conversation ended with a {last.kind} step in {last.status}`
	end
	return "failed", `the conversation went idle after a {last.kind} step without a final message`
end

function Antigravity.start(connection: Connection, request: Request): (string?, string?)
	local model, unavailable = Antigravity.resolveModel(connection.catalog, request.model)
	if not model then
		return nil, unavailable
	end
	assert(#request.workspaces > 0, "expected at least one workspace")
	local uris = {}
	for _, path in request.workspaces do
		table.insert(uris, Antigravity.fileUri(path))
	end
	local started, problem = Antigravity.call(
		connection,
		SERVER .. "StartCascade",
		json.object({
			source = "CORTEX_TRAJECTORY_SOURCE_AGENT_API",
			trajectoryType = "CORTEX_TRAJECTORY_TYPE_CASCADE",
			interactionMode = "INTERACTION_MODE_INTERACTIVE",
			workspaceUris = uris,
		})
	)
	local id = started and started.cascadeId
	if not started or type(id) ~= "string" or id == "" then
		return nil, problem or "StartCascade returned no conversation id"
	end
	local bound = strings(started.workspaceUris)
	if table.concat(bound, "\n") ~= table.concat(uris, "\n") then
		return nil, `conversation {id} bound {table.concat(bound, ", ")} instead of {table.concat(uris, ", ")}`
	end
	local _, titleProblem = Antigravity.call(
		connection,
		CONVERSATIONS .. "UpdateConversation",
		json.object({ conversationId = id, annotations = json.object({ title = request.title }) })
	)
	if titleProblem then
		return nil, titleProblem
	end
	local _, sendProblem = Antigravity.call(
		connection,
		SERVER .. "SendUserCascadeMessage",
		json.object({
			cascadeId = id,
			items = { json.object({ text = request.prompt }) },
			cascadeConfig = json.object({ plannerConfig = json.object({ planModel = model }) }),
		})
	)
	if sendProblem then
		return nil, sendProblem
	end
	return id, nil
end

function Antigravity.cancel(connection: Connection, conversation: string): string?
	local _, problem =
		Antigravity.call(connection, SERVER .. "CancelCascadeInvocation", json.object({ cascadeId = conversation }))
	return problem
end

local function summary(outcome: Outcome, conversation: string, detail: string, last: string?): string
	local lines = {
		`Verdict: {if outcome == "blocked" then "blocked" else "finding"}`,
		"Commits: unknown; read the worktree",
		"Checks: none reported",
		"Frames: none",
		`Unproven: the helper's work; Antigravity conversation {conversation} ended {outcome} before a final report`,
		`Next: open conversation {conversation} in Antigravity: {detail}`,
	}
	if last then
		table.insert(lines, "")
		table.insert(lines, "Last message:")
		table.insert(lines, last)
	end
	return table.concat(lines, "\n") .. "\n"
end

local function settled(steps: { Step }): number
	for index, step in steps do
		if not FINAL[step.status] then
			return index - 1
		end
	end
	return #steps
end

local function poll(connection: Connection, conversation: string, steps: { Step }): (string?, string?)
	local offset = settled(steps)
	local page, problem = Antigravity.call(
		connection,
		SERVER .. "GetCascadeTrajectorySteps",
		json.object({ cascadeId = conversation, stepOffset = offset })
	)
	if not page then
		return nil, problem
	end
	for index = #steps, offset + 1, -1 do
		table.remove(steps, index)
	end
	for _, value in json.asArray(page.steps) or {} do
		table.insert(steps, Antigravity.step(value))
	end
	local state, stateProblem =
		Antigravity.call(connection, CONVERSATIONS .. "GetConversation", json.object({ conversationId = conversation }))
	if not state then
		return nil, stateProblem
	end
	local run = (json.asObject(state.state) or EMPTY).runState
	return if type(run) == "string" then run else "RUN_STATE_UNSPECIFIED", nil
end

type Helpers = { running: number, total: number }

local function busy(connection: Connection, conversation: string, depth: number): (Helpers?, string?)
	local helpers: Helpers = { running = 0, total = 0 }
	local token: string? = nil
	repeat
		local listed, problem = Antigravity.call(
			connection,
			CONVERSATIONS .. "ListConversations",
			json.object({
				parentConversationId = conversation,
				pageSize = 100,
				includeArchived = true,
				pageToken = token,
			})
		)
		if not listed then
			return nil, problem
		end
		for _, value in json.asArray(listed.conversations) or {} do
			local child = json.asObject(value) or EMPTY
			local run = (json.asObject(child.state) or EMPTY).runState
			local id = child.id
			helpers.total += 1
			if run ~= "RUN_STATE_IDLE" then
				helpers.running += 1
			elseif depth < 3 and type(id) == "string" then
				local nested, nestedProblem = busy(connection, id, depth + 1)
				if not nested then
					return nil, nestedProblem
				end
				helpers.running += nested.running
				helpers.total += nested.total
			end
		end
		local next = listed.nextPageToken
		token = if type(next) == "string" and next ~= "" then next else nil
	until not token
	return helpers, nil
end

function Antigravity.wait(connection: Connection, conversation: string, request: Request, deps: Deps): Result
	local deadline = if request.timeout then deps.now() + request.timeout else nil
	local steps: { Step } = {}
	local failures = 0
	local idle = 0
	local settledAt: number? = nil
	local quiet = 0
	local delegated = false
	while true do
		deps.sleep(request.poll)
		local run, problem = poll(connection, conversation, steps)
		local helpers = 0
		if run == "RUN_STATE_IDLE" then
			local counts, busyProblem = busy(connection, conversation, 1)
			run, problem = if counts then run else nil, busyProblem
			helpers = if counts then counts.running else 0
			delegated = delegated or (counts ~= nil and counts.total > 0)
		end
		if not run then
			failures += 1
			if failures >= 5 then
				local detail = `Antigravity stopped answering: {problem}`
				return {
					conversation = conversation,
					outcome = "failed",
					report = summary("failed", conversation, detail, lastResponse(steps)),
				}
			end
			continue
		end
		failures = 0
		local outcome, detail = Antigravity.verdict(steps, run, helpers)
		idle = if outcome == "failed" then idle + 1 else 0
		quiet = if outcome == "done" and settledAt == #steps then quiet + 1 else 0
		settledAt = if outcome == "done" then #steps else nil
		if quiet >= (if delegated then 3 else 1) then
			return { conversation = conversation, outcome = "done", report = detail }
		elseif outcome == "blocked" or (outcome == "failed" and idle >= 2) then
			return {
				conversation = conversation,
				outcome = outcome,
				report = summary(outcome, conversation, detail, lastResponse(steps)),
			}
		end
		if deadline and deps.now() >= deadline then
			local cancelled = Antigravity.cancel(connection, conversation)
			local expired = ("no final message within %ds%s"):format(
				assert(request.timeout),
				if cancelled then "; cancelling failed: " .. cancelled else "; the run was cancelled"
			)
			return {
				conversation = conversation,
				outcome = "timeout",
				report = summary("timeout", conversation, expired, lastResponse(steps)),
			}
		end
	end
end

function Antigravity.parseArgs(args: { string }): (Request?, string?, string?)
	local workdir, report, model = args[1], args[2], args[3]
	if not workdir or not report or not model then
		return nil,
			nil,
			"usage: antigravity-helper <workdir> <report> <model> [--workspace <dir>]... [--title <text>] [--timeout <seconds>] [--poll <seconds>]"
	end
	local request: Request = {
		workspaces = { workdir },
		prompt = "",
		model = model,
		title = string.match(workdir, "([^/]+)/*$") or workdir,
		poll = 15,
	}
	local index = 4
	while index <= #args do
		local flag, value = args[index], args[index + 1]
		if not value then
			return nil, nil, `{flag} needs a value`
		end
		if flag == "--workspace" then
			table.insert(request.workspaces, value)
		elseif flag == "--title" then
			request.title = value
		elseif flag == "--timeout" or flag == "--poll" then
			local seconds = tonumber(value)
			if not seconds or seconds <= 0 then
				return nil, nil, `{flag} needs a positive number of seconds`
			end
			if flag == "--timeout" then
				request.timeout = seconds
			else
				request.poll = seconds
			end
		else
			return nil, nil, `unknown option {flag}`
		end
		index += 2
	end
	for _, path in request.workspaces do
		if string.sub(path, 1, 1) ~= "/" then
			return nil, nil, `workspace {path} must be an absolute path`
		end
	end
	return request, report, nil
end

function Antigravity.harness(options: HarnessOptions): Harness
	local models = options.models or Antigravity.MODELS
	return {
		engine = "antigravity",
		command = options.command or "lute",
		models = { heavy = models.heavy, medium = models.medium, light = models.light },
		reportOnStdout = false,
		args = function(tree: string, report: string, model: string, _effort: string?): { string }
			local args = { "run", options.script, tree, report, model }
			for _, value in if options.extra then options.extra(tree) else {} do
				table.insert(args, value)
			end
			return args
		end,
		exhaustedUntil = Quota({ Antigravity.EXHAUSTED }, {}, 3600),
	}
end

return table.freeze(Antigravity)
