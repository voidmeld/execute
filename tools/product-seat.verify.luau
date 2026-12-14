--!strict

local Bdd = require("@verify/src/bdd")
local Brief = require("./lib/operator-brief")
local Reports = require("./lib/lane-reports")
local Seat = require("./lib/product-seat")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Verify = require("@verify/src/core")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect
	test.it("reviews optional supervisor messages before open rows and surfaces unreadable inputs", function()
		Temporary.run(Temporary.root(), "seat", function(repo)
			local lanes: Brief.Lanes = {
				repo = repo,
				stateDir = "state",
				trees = repo,
				branchPrefix = "lane/",
				trunk = "main",
				markers = "doing",
				quietAfter = 600,
				capSeconds = function()
					return nil
				end,
				moves = {
					continue = "",
					review = "",
					stop = "",
					retry = "",
					restack = "",
					claim = "",
					landing = "",
					finish = "",
					discard = "",
				},
			}
			local header = "| ID | Requirement | Measure | Scenario | Status |\n| --- | --- | --- | --- | --- |\n"
			local passed = "| P-01 | Walk | 3 steps | walk | pass: live=r1 frames=r1/frames clips=r1/clips |\n"
			local files: { [string]: string } = {
				["ACCEPTANCE.md"] = header .. passed .. "| P-02 | Jump | 1 m | jump | source-pass |",
				["OWNER.md"] = "- [ ] choose a reference\n- [x] resolved",
				["/local/inbox"] = "  \nreview the last run\n",
			}
			local function absent(): nil
				return nil
			end
			local host: Seat.Host = {
				brief = {
					run = function()
						return ""
					end,
					now = function()
						return 0
					end,
					modified = absent,
					created = absent,
					identity = absent,
				},
				reports = Reports.store(repo .. "/state"),
				read = function(path)
					return assert(files[path], "cannot read " .. path)
				end,
			}
			local function compose(inbox: string?): string
				return Brief.compose(Seat.sources(lanes, host, inbox), "idle", 8)
			end
			local output = compose(nil)
			expect(output:find("Next\n  P-02 source-pass -> run jump live", 1, true)):toBe(1)
			expect(output:find("choose a reference", 1, true) ~= nil):toBe(true)
			expect(output:find("resolved", 1, true)):toBe(nil)
			expect(output:find("Supervisor", 1, true)):toBe(nil)
			expect(compose("/local/inbox"):match("^Next\n  (.-) %->")):toBe("message: review the last run")
			expect(compose("missing"):find("Next\n  Supervisor unknown", 1, true)):toBe(1)
			expect(output:find("Dispatch", 1, true)):toBe(nil)
			local mode = "solo"
			host.mode = function()
				return assert(if mode == "" then nil else mode, "invalid dispatch-mode")
			end
			expect(compose(nil):find("\nBroken\n  none\nDispatch\n  mode solo\nReports\n", 1, true) ~= nil):toBe(true)
			expect(compose(nil):find("Next\n  P-02 source-pass", 1, true)):toBe(1)
			mode = ""
			expect(compose(nil):find("Next\n  Dispatch unknown", 1, true)):toBe(1)
			host.mode = nil
			files["ACCEPTANCE.md"] = header .. passed
			expect(compose(nil):find("Next\n  idle", 1, true)):toBe(1)
			files["ACCEPTANCE.md"] = header .. "| P-01 | Walk | 3 steps | walk | pass: source |"
			expect(compose(nil):find("Next\n  Acceptance unknown", 1, true)):toBe(1)
			return true
		end)
	end)
end
