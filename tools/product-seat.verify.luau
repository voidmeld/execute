--!strict
local Double = require("./test-double")
local Brief = require("./lib/operator-brief")
local Checklist = require("./lib/checklist")
local Reports = require("./lib/lane-reports")
local Seat = require("./lib/product-seat")
local Lanes = require("./test-lanes")
local spec = require("./spec")
return spec(function(_, expect, _, inDirectory)
	inDirectory(
		"reviews optional supervisor messages before open rows and surfaces unreadable inputs",
		"seat",
		function(repo)
			local lanes = Lanes.seat(repo)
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
					run = Double.returns(""),
					now = Double.returns(0),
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
			expect(output):toContain("choose a reference")
			expect(output:find("resolved", 1, true)):toBe(nil)
			expect(output:find("Supervisor", 1, true)):toBe(nil)
			expect(compose("/local/inbox"):match("^Next\n  (.-) %->")):toBe("message: review the last run")
			expect(compose("missing"):find("Next\n  Supervisor unknown", 1, true)):toBe(1)
			expect(output:find("Dispatch", 1, true)):toBe(nil)
			local mode = "solo"
			host.mode = function()
				return assert(if mode == "" then nil else mode, "invalid dispatch-mode")
			end
			expect(compose(nil)):toContain("\nBroken\n  none\nDispatch\n  mode solo\nReports\n")
			expect(compose(nil):find("Next\n  P-02 source-pass", 1, true)):toBe(1)
			mode = ""
			expect(compose(nil):find("Next\n  Dispatch unknown", 1, true)):toBe(1)
			host.mode = nil
			files["ACCEPTANCE.md"] = "# Ledger\n\n- [Move](acceptance/move.md)\n- [Jump](acceptance/jump.md)\n"
			files["acceptance/move.md"] = header .. passed
			files["acceptance/jump.md"] = header .. "| P-02 | Jump | 1 m | jump | fail |"
			expect(compose(nil):find("Next\n  P-02 fail -> measure jump on the trunk", 1, true)):toBe(1)
			expect(compose(nil)):toContain("\n  burn-down: 2 rows, pass 1, ")
			files["acceptance/jump.md"] = nil
			expect(
				compose(nil):find(
					"Next\n  Acceptance unknown: ACCEPTANCE.md:4: links to acceptance/jump.md, which does",
					1,
					true
				)
			):toBe(1)
			files["ACCEPTANCE.md"] = header .. passed
			expect(compose(nil):find("Features", 1, true)):toBe(nil)
			local map: Checklist.FeatureMap = { features = 2, unscripted = 1, findings = {} }
			host.features = function()
				return map
			end
			expect(compose(nil):find("Next\n  idle", 1, true)):toBe(1)
			expect(compose(nil)):toContain("\nFeatures\n  feature map: 2 features, without scenario 1, findings 0")
			map.findings = { { path = "ACCEPTANCE.md", line = 4, fact = "P-03 appears in no feature row" } }
			expect(compose(nil):match("^Next\n  (.-)\n")):toBe(
				"ACCEPTANCE.md:4: P-03 appears in no feature row -> fix the feature map, then pass the product check"
			)
			host.features = nil
			files["ACCEPTANCE.md"] = header .. passed
			expect(compose(nil):find("Next\n  idle", 1, true)):toBe(1)
			files["ACCEPTANCE.md"] = header .. "| P-01 | Walk | 3 steps | walk | pass: source |"
			expect(compose(nil):find("Next\n  Acceptance unknown", 1, true)):toBe(1)
		end
	)
end)
