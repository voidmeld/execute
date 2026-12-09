--!strict
local json = require("@std/json")
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local Antigravity = require("./lib/antigravity-harness")

local TOKEN = "fixture-session-secret"
local HOME = "/home/owner"
local DAEMON = HOME .. "/.gemini/antigravity/daemon"

type Call = { method: string, body: json.Object, headers: { [string]: string } }
type Reply = (body: json.Object) -> (number, string)

local function catalog(): json.Object
	return json.object({
		models = json.object({
			["lite-1"] = json.object({ model = "MODEL_LITE" }),
			["quick-1"] = json.object({ model = "MODEL_QUICK" }),
			["deep-xhigh"] = json.object({
				model = "MODEL_DEEP",
				quotaInfo = json.object({ remainingFraction = 0.5 }),
			}),
			["spent-1"] = json.object({
				model = "MODEL_SPENT",
				quotaInfo = json.object({ remainingFraction = 0, resetTime = "2026-12-09T07:54:27Z" }),
			}),
		}),
		tieredModelIds = json.object({
			flashLite = { "lite-1" },
			flash = { "quick-1" },
			pro = { "retired-1", "deep-xhigh" },
		}),
	})
end

local function server(routes: { [string]: Reply }): (Antigravity.Post, { Call })
	local calls: { Call } = {}
	local function post(url: string, headers: { [string]: string }, body: string): (number, string)
		local method = assert(string.match(url, "^http://127%.0%.0%.1:4242/(.+)$"), url)
		local decoded = json.asObject(json.deserialize(body)) or json.object({})
		table.insert(calls, { method = method, body = decoded, headers = headers })
		local route = routes[assert(string.match(method, "([^/]+)$"))]
		if not route then
			return 404, "{}"
		end
		return route(decoded)
	end
	return post, calls
end

local function ok(value: json.Object): (number, string)
	return 200, json.serialize(value)
end

local function deps(post: Antigravity.Post, files: { [string]: string }?): (Antigravity.Deps, { number })
	local clock = { 1000 }
	local hub = files
		or { [DAEMON .. "/hub_4242.json"] = json.serialize(json.object({ httpPort = 4242, csrfToken = TOKEN })) }
	return {
		readFile = function(path: string): string?
			return hub[path]
		end,
		listDirectory = function(path: string): { string }
			local names = {}
			for file in hub do
				local name = string.match(file, "^(.*)/([^/]+)$")
				if name == path then
					table.insert(names, (assert(string.match(file, "([^/]+)$"))))
				end
			end
			return names
		end,
		post = post,
		now = function(): number
			return clock[1]
		end,
		sleep = function(seconds: number)
			clock[1] += seconds
		end,
	},
		clock
end

local function connection(post: Antigravity.Post): Antigravity.Connection
	return { address = "127.0.0.1:4242", token = TOKEN, post = post, catalog = catalog() }
end

local function step(kind: string, status: string, response: string?, calls: boolean?): json.Object
	local object = json.object({ type = "CORTEX_STEP_TYPE_" .. kind, status = "CORTEX_STEP_STATUS_" .. status })
	if response or calls then
		object.plannerResponse = json.object({
			response = response,
			toolCalls = if calls then { json.object({ name = "edit" }) } else nil,
		})
	end
	return object
end

type Frame = { steps: { json.Object }, run: string, subagents: { string }? }

local function timeline(frames: { Frame }, clock: { number }): (Antigravity.Post, { Call })
	local start = clock[1]
	local function frame(): Frame
		return frames[math.min(#frames, math.max(1, (clock[1] - start) // 10))]
	end
	return server({
		GetCascadeTrajectorySteps = function(body: json.Object): (number, string)
			local offset = body.stepOffset
			local all = frame().steps
			return ok(
				json.object({ steps = { table.unpack(all, (if type(offset) == "number" then offset else 0) + 1) } })
			)
		end,
		GetConversation = function(): (number, string)
			return ok(json.object({ state = json.object({ runState = frame().run }) }))
		end,
		ListConversations = function(body: json.Object): (number, string)
			local parent = body.parentConversationId
			local children = {}
			if type(parent) == "string" and string.match(parent, "^c%-") then
				for index, run in frame().subagents or {} do
					table.insert(children, json.object({ id = `sub-{index}`, state = json.object({ runState = run }) }))
				end
			end
			return ok(json.object({ conversations = children }))
		end,
		CancelCascadeInvocation = function(): (number, string)
			return ok(json.object({}))
		end,
	})
end

local function request(timeout: number?): Antigravity.Request
	return {
		workspaces = { "/work/lane one" },
		prompt = "Do the brief.",
		model = "flash",
		title = "lane one",
		timeout = timeout,
		poll = 10,
	}
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect

	describe("antigravity connection", function()
		it("refuses when the app has written no language server hub", function()
			local post = server({})
			local fake = deps(post, {})
			local connected, problem = Antigravity.connect(HOME, fake)
			expect(connected):toBeNil()
			expect(problem):toContain("Antigravity is not running")
			expect(problem):toContain("no language server hub file in " .. DAEMON)
		end)

		it("refuses when the hub's language server does not answer, without echoing the token", function()
			local post = server({
				GetAvailableModels = function(): (number, string)
					return 403, "csrf mismatch for " .. TOKEN
				end,
			})
			local connected, problem = Antigravity.connect(HOME, (deps(post)))
			expect(connected):toBeNil()
			expect(problem):toContain("Antigravity is not running")
			expect(problem):toContain("HTTP 403: csrf mismatch for <redacted>")
			expect(string.find(assert(problem), TOKEN, 1, true)):toBeNil()
			local unreachable = deps(function(): (number, string)
				return 0, "connection refused"
			end)
			local _, refused = Antigravity.connect(HOME, unreachable)
			expect(refused):toContain("could not reach the language server: connection refused")
		end)

		it("connects through the hub's port and sends the token only as a header", function()
			local post, calls = server({
				GetAvailableModels = function(): (number, string)
					return ok(json.object({ response = catalog() }))
				end,
			})
			local connected = assert(Antigravity.connect(HOME, (deps(post))))
			expect(connected.address):toBe("127.0.0.1:4242")
			expect(calls[1].method):toBe("exa.language_server_pb.LanguageServerService/GetAvailableModels")
			expect(calls[1].headers["x-codeium-csrf-token"]):toBe(TOKEN)
			expect(json.serialize(calls[1].body)):toBe("{}")
			expect(json.asObject(connected.catalog.models)):toBeTruthy()
		end)
	end)

	describe("antigravity models", function()
		it("maps tier aliases through the catalog's tiers and passes ids and enums through", function()
			local models = catalog()
			expect((Antigravity.resolveModel(models, "flash_lite"))):toBe("MODEL_LITE")
			expect((Antigravity.resolveModel(models, "flash"))):toBe("MODEL_QUICK")
			expect((Antigravity.resolveModel(models, "pro"))):toBe("MODEL_DEEP")
			expect((Antigravity.resolveModel(models, "deep-xhigh"))):toBe("MODEL_DEEP")
			expect((Antigravity.resolveModel(models, "MODEL_PLACEHOLDER_M9"))):toBe("MODEL_PLACEHOLDER_M9")
			local missing, problem = Antigravity.resolveModel(models, "retired-1")
			expect(missing):toBeNil()
			expect(problem):toBe(
				"model retired-1 is not offered; use flash_lite, flash, pro or one of: deep-xhigh, lite-1, quick-1, spent-1"
			)
		end)

		it("reports an exhausted model so the queue holds new starts until its reset", function()
			local spent, problem = Antigravity.resolveModel(catalog(), "spent-1")
			expect(spent):toBeNil()
			expect(problem):toBe("antigravity quota exhausted for spent-1; resets at 2026-12-09T07:54:27Z")
			local harness = Antigravity.harness({ script = "tools/antigravity-helper.luau" })
			local log = "antigravity: started\nantigravity: " .. assert(problem) .. "\n"
			expect(harness.exhaustedUntil(log, 1796700000)):toBe(1796802867)
			expect(harness.exhaustedUntil("antigravity: done conversation x\n", 1796700000)):toBeNil()
		end)

		it(
			"builds a secondary harness with light, medium and heavy on explicit Gemini model ids, heavy on Neon at maximum thinking",
			function()
				local harness = Antigravity.harness({
					script = "/opt/execute/tools/antigravity-helper.luau",
					extra = function(tree: string): { string }
						return { "--workspace", tree .. "-notes", "--timeout", "7200" }
					end,
				})
				expect(harness.engine):toBe("antigravity")
				expect(harness.command):toBe("lute")
				expect(harness.reportOnStdout):toBe(false)
				expect(harness.models):toEqual({
					heavy = "gemini-4-neon-xhigh",
					medium = "gemini-4-hydrogen-tiered-high",
					light = "gemini-3.5-flash-lite",
				})
				expect(harness.args("/trees/a", "/reports/a.txt", "flash")):toEqual({
					"run",
					"/opt/execute/tools/antigravity-helper.luau",
					"/trees/a",
					"/reports/a.txt",
					"flash",
					"--workspace",
					"/trees/a-notes",
					"--timeout",
					"7200",
				})
				local chosen = Antigravity.harness({
					script = "helper.luau",
					command = "/usr/local/bin/lute",
					models = { heavy = "deep-xhigh", medium = "quick-1", light = "lite-1" },
				})
				expect(chosen.command):toBe("/usr/local/bin/lute")
				expect(chosen.models.heavy):toBe("deep-xhigh")
			end
		)
	end)

	describe("antigravity conversation", function()
		it("binds the workdir, titles the conversation and sends the brief on the resolved model", function()
			local post, calls = server({
				StartCascade = function(body: json.Object): (number, string)
					return ok(json.object({ cascadeId = "c-1", workspaceUris = body.workspaceUris }))
				end,
				UpdateConversation = function(): (number, string)
					return ok(json.object({ id = "c-1" }))
				end,
				SendUserCascadeMessage = function(): (number, string)
					return ok(json.object({}))
				end,
			})
			local multi = request()
			table.insert(multi.workspaces, "/work/notes/")
			expect(Antigravity.start(connection(post), multi)):toBe("c-1")
			expect(#calls):toBe(3)
			expect(calls[1].body.workspaceUris):toEqual({ "file:///work/lane%20one", "file:///work/notes" })
			expect(calls[1].body.source):toBe("CORTEX_TRAJECTORY_SOURCE_AGENT_API")
			expect(calls[2].method):toBe("product.v1.ConversationService/UpdateConversation")
			expect(calls[2].headers["x-antigravity-csrf-token"]):toBe(TOKEN)
			expect(json.serialize(calls[2].body.annotations)):toBe('{"title":"lane one"}')
			expect(json.serialize(calls[3].body.items)):toBe('[{"text":"Do the brief."}]')
			expect(json.serialize(calls[3].body.cascadeConfig)):toBe('{"plannerConfig":{"planModel":"MODEL_QUICK"}}')
		end)

		it("refuses a conversation the server bound to another folder or an unknown model", function()
			local post, calls = server({
				StartCascade = function(): (number, string)
					return ok(json.object({ cascadeId = "c-2", workspaceUris = { "file:///elsewhere" } }))
				end,
			})
			local started, problem = Antigravity.start(connection(post), request())
			expect(started):toBeNil()
			expect(problem):toBe("conversation c-2 bound file:///elsewhere instead of file:///work/lane%20one")
			local unknown = request()
			unknown.model = "retired-1"
			local _, modelProblem = Antigravity.start(connection(post), unknown)
			expect(modelProblem):toContain("model retired-1 is not offered")
			expect(#calls):toBe(1)
		end)

		it("waits through the idle start and tool steps, then returns the final message", function()
			local fake, clock = deps((server({})))
			local post, calls = timeline({
				{ steps = { step("USER_INPUT", "DONE") }, run = "RUN_STATE_IDLE" },
				{
					steps = { step("USER_INPUT", "DONE"), step("PLANNER_RESPONSE", "DONE", "Editing.", true) },
					run = "RUN_STATE_RUNNING",
				},
				{
					steps = {
						step("USER_INPUT", "DONE"),
						step("PLANNER_RESPONSE", "DONE", "Editing.", true),
						step("CODE_ACTION", "DONE"),
						step("PLANNER_RESPONSE", "GENERATING"),
					},
					run = "RUN_STATE_IDLE",
				},
				{
					steps = {
						step("USER_INPUT", "DONE"),
						step("PLANNER_RESPONSE", "DONE", "Editing.", true),
						step("CODE_ACTION", "DONE"),
						step("PLANNER_RESPONSE", "DONE", "Verdict: ready\nCommits: abc123"),
					},
					run = "RUN_STATE_IDLE",
				},
			}, clock)
			local result = Antigravity.wait(connection(post), "c-1", request(), fake)
			expect(result.outcome):toBe("done")
			expect(result.report):toBe("Verdict: ready\nCommits: abc123")
			local offsets = {}
			for _, call in calls do
				if call.method == "exa.language_server_pb.LanguageServerService/GetCascadeTrajectorySteps" then
					table.insert(offsets, call.body.stepOffset)
				end
			end
			expect(offsets):toEqual({ 0, 1, 2, 3, 4 })
		end)

		it("takes the final message only after every subagent is idle and its report is answered", function()
			local fake, clock = deps((server({})))
			local started = { step("USER_INPUT", "DONE"), step("PLANNER_RESPONSE", "DONE", "Auditing in parallel.") }
			local partial = table.clone(started)
			table.insert(partial, step("SYSTEM_MESSAGE", "DONE"))
			table.insert(partial, step("PLANNER_RESPONSE", "DONE", "One report in; waiting on the other."))
			local final = table.clone(partial)
			table.insert(final, step("SYSTEM_MESSAGE", "DONE"))
			table.insert(final, step("PLANNER_RESPONSE", "DONE", "All findings are in."))
			local idle = { "RUN_STATE_IDLE", "RUN_STATE_IDLE" }
			local post = timeline({
				{ steps = started, run = "RUN_STATE_IDLE", subagents = { "RUN_STATE_RUNNING", "RUN_STATE_IDLE" } },
				{ steps = partial, run = "RUN_STATE_IDLE", subagents = idle },
				{ steps = partial, run = "RUN_STATE_IDLE", subagents = idle },
				{ steps = final, run = "RUN_STATE_IDLE", subagents = idle },
			}, clock)
			local result = Antigravity.wait(connection(post), "c-7", request(), fake)
			expect(result.outcome):toBe("done")
			expect(result.report):toBe("All findings are in.")
			expect(clock[1]):toBe(1070)
		end)

		it("stops with a blocked report when a step waits for a decision in the app", function()
			local fake, clock = deps((server({})))
			local post = timeline({
				{
					steps = {
						step("USER_INPUT", "DONE"),
						step("PLANNER_RESPONSE", "DONE", "I need to run the installer.", true),
						step("RUN_COMMAND", "WAITING"),
					},
					run = "RUN_STATE_RUNNING",
				},
			}, clock)
			local result = Antigravity.wait(connection(post), "c-3", request(), fake)
			expect(result.outcome):toBe("blocked")
			expect(result.report):toContain("Verdict: blocked\n")
			expect(result.report):toContain(
				"Next: open conversation c-3 in Antigravity: a CORTEX_STEP_TYPE_RUN_COMMAND step waits for a decision in the Antigravity app"
			)
			expect(result.report):toContain("Last message:\nI need to run the installer.")
		end)

		it("fails only after the conversation stays idle without a final message", function()
			local fake, clock = deps((server({})))
			local post = timeline({
				{ steps = { step("USER_INPUT", "DONE"), step("RUN_COMMAND", "ERROR") }, run = "RUN_STATE_IDLE" },
			}, clock)
			local result = Antigravity.wait(connection(post), "c-4", request(), fake)
			expect(result.outcome):toBe("failed")
			expect(clock[1]):toBe(1020)
			expect(result.report):toContain(
				"the conversation ended with a CORTEX_STEP_TYPE_RUN_COMMAND step in CORTEX_STEP_STATUS_ERROR"
			)
		end)

		it("cancels a run that outlives its timeout and reports the last message", function()
			local fake, clock = deps((server({})))
			local post, calls = timeline({
				{
					steps = { step("USER_INPUT", "DONE"), step("PLANNER_RESPONSE", "DONE", "Still reading.", true) },
					run = "RUN_STATE_RUNNING",
				},
			}, clock)
			local result = Antigravity.wait(connection(post), "c-5", request(30), fake)
			expect(result.outcome):toBe("timeout")
			expect(calls[#calls].method):toBe("exa.language_server_pb.LanguageServerService/CancelCascadeInvocation")
			expect(json.serialize(calls[#calls].body)):toBe('{"cascadeId":"c-5"}')
			expect(result.report):toContain("no final message within 30s; the run was cancelled")
			expect(result.report):toContain("Last message:\nStill reading.")
		end)

		it("gives up when the app stops answering", function()
			local fake = deps(function(): (number, string)
				return 0, "connection refused"
			end)
			local result = Antigravity.wait(connection(fake.post), "c-6", request(), fake)
			expect(result.outcome):toBe("failed")
			expect(result.report):toContain(
				"Antigravity stopped answering: GetCascadeTrajectorySteps could not reach the language server: connection refused"
			)
		end)
	end)

	describe("antigravity helper arguments", function()
		it("reads the workdir, report and model, then options", function()
			local parsed, report = Antigravity.parseArgs({
				"/trees/lane",
				"/reports/lane.txt",
				"pro",
				"--workspace",
				"/notes",
				"--title",
				"lane probe",
				"--timeout",
				"60",
				"--poll",
				"5",
			})
			local request = assert(parsed)
			expect(report):toBe("/reports/lane.txt")
			expect(request.workspaces):toEqual({ "/trees/lane", "/notes" })
			expect(request.title):toBe("lane probe")
			expect(request.timeout):toBe(60)
			expect(request.poll):toBe(5)
			local trailing = Antigravity.parseArgs({ "/trees/lane/", "/r", "flash" })
			expect(assert(trailing).title):toBe("lane")
		end)

		it("rejects missing arguments, relative paths and unknown options", function()
			local _, _, usage = Antigravity.parseArgs({ "/trees/lane" })
			expect(usage):toContain("usage: antigravity-helper <workdir> <report> <model>")
			expect((select(3, Antigravity.parseArgs({ "trees/lane", "/r", "flash" })))):toBe(
				"workspace trees/lane must be an absolute path"
			)
			expect((select(3, Antigravity.parseArgs({ "/t", "/r", "flash", "--poll", "0" })))):toBe(
				"--poll needs a positive number of seconds"
			)
			expect((select(3, Antigravity.parseArgs({ "/t", "/r", "flash", "--model" })))):toBe("--model needs a value")
			expect((select(3, Antigravity.parseArgs({ "/t", "/r", "flash", "--model", "x" })))):toBe(
				"unknown option --model"
			)
		end)
	end)
end
