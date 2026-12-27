--!strict

local Checklist = require("./lib/checklist")
local Verify = require("@verify/src/core")
local Bdd = require("@verify/src/bdd")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local text = table.concat({
		"| ID | Requirement | Scenario | Status |",
		"| --- | --- | --- | --- |",
		"| C1-CO-01 | Twelve classes | `classes` | partial: four checked |",
		"| C1-CO-02 | Kill time | `new: kill_time` | Fail on record |",
		"| C1-CO-03 | Cue | | unmeasured |",
		"| C1-CO-04 | Ring | `ring` | Pass (run 14) |",
		"| C1-CO-05 | Drift | `drift` | source pass: headless only |",
		"| note | not a row | x | pass |",
	}, "\n")
	test.it("counts rows by status and the rows without a scenario", function()
		local rows = Checklist.rows(text, "C1%-%u%u%-%d+")
		test.expect(#rows):toBe(5)
		local tally = Checklist.tally(rows)
		test.expect(tally.counts):toEqual({ partial = 1, fail = 1, unmeasured = 1, pass = 1, ["source-pass"] = 1 })
		test.expect(tally.unscripted):toBe(2)
		test.expect(Checklist.line("total", tally))
			:toBe("total: 5 rows, pass 1, source-pass 1, partial 1, fail 1, unmeasured 1, without scenario 2")
	end)
	test.it("reads source pass with a space or a hyphen and files an unknown status under other", function()
		test.expect(Checklist.status("Source pass, played pending")):toBe("source-pass")
		test.expect(Checklist.status("source-pass")):toBe("source-pass")
		test.expect(Checklist.status("blocked")):toBe("other")
	end)

	local header = "| ID | Requirement | Measure | Scenario | Status |\n| --- | --- | --- | --- | --- |\n"
	local proof = "pass: live=r17 frames=r17/checkpoints/ clips=r17/motion/"
	local function row(id: string, scenario: string, status: string): string
		return ("| %s | Walk | 3 steps | %s | %s |\n"):format(id, scenario, status)
	end
	test.it("keeps escaped pipes in their cells when counting failures and missing scenarios", function()
		local ledger = header
			.. table.concat({
				[[| P-01 | A \| B | left \|| walk | fail: expected A \| pass |]],
				[[| P-02 | Turn | angle | new: left \| right | partial |]],
				[[| P-03 | Stop | time || fail: early \| late |]],
			}, "\n")
		local rows = Checklist.rows(ledger, "P%-%d+")
		test.expect(rows[1].status):toBe("fail")
		test.expect(rows[1].scenario):toBe("walk")
		test.expect(rows[2].scenario):toBe([[new: left \| right]])
		test.expect(rows[3].scenario):toBe("")
		local expected = { rows = 3, counts = { fail = 2, partial = 1 }, unscripted = 2 }
		test.expect(Checklist.tally(rows)):toEqual(expected)
		test.expect(Checklist.tally(Checklist.ledger(ledger))):toEqual(expected)
	end)
	test.it("splits on a pipe only after an even number of backslashes", function()
		local rows = Checklist.rows([[| P-01 | left\\\|right\\| pass \| failed |]], "P%-%d+")
		test.expect(rows[1].scenario):toBe([[left\\\|right\\]])
		test.expect(rows[1].status):toBe("pass")
		test.expect(rows[1].mixed):toBe(true)
	end)
	test.it("reserves acceptance passes for a named live scenario with both captures", function()
		local rows =
			Checklist.ledger(header .. row("P-01", "walk", proof) .. row("P-02", "new: jump", "source-pass: unit"))
		test.expect(Checklist.tally(rows))
			:toEqual({ rows = 2, counts = { pass = 1, ["source-pass"] = 1 }, unscripted = 1 })
		for _, status in
			{
				"pass",
				"pass: run 3",
				"pass: source inspected",
				"pass: live=r17 frames=a",
				"pass: live=r17 clips=b",
				"pass: frames=a clips=b",
				"pass: live=r17 frames=a clips=a",
				"passing",
				"source pass",
				"blocked",
			}
		do
			test.expect(pcall(Checklist.ledger, header .. row("P-01", "walk", status))):toBe(false)
		end
		for _, scenario in { "", "new: walk", "[scenario]", "New:walk" } do
			test.expect(pcall(Checklist.ledger, header .. row("P-01", scenario, proof))):toBe(false)
		end
	end)
	test.it("rejects missing, malformed and duplicate rows instead of reporting a clean ledger", function()
		local valid = row("P-01", "walk", proof)
		for _, text in
			{
				"",
				header,
				valid,
				header .. valid .. valid,
				header .. valid .. "| P-02 | fail |",
				header .. [[| P-02 | Walk | 3 steps | walk | fail | extra \|]],
				header .. valid .. row("bad", "", "fail"),
			}
		do
			test.expect(pcall(Checklist.ledger, text)):toBe(false)
		end
	end)

	test.it("reads a ledger split across linked files in link order and validates the whole set", function()
		local files: { [string]: string } = {
			["acceptance/move.md"] = "# Move\n\n"
				.. header
				.. row("M-01", "walk", proof)
				.. row("M-02", "new: run", "fail"),
			["acceptance/fight.md"] = header .. row("F-01", "strike", "source-pass: unit"),
			["docs/ledger/a.md"] = header .. row("A-01", "", "unmeasured"),
			["notes.md"] = "No table here.\n",
		}
		local function read(path: string): string?
			return files[path]
		end
		local guide = "# Acceptance ledger\n\nFollow the [guide](https://example.invalid/guide#rows).\n\n"
		local index = guide .. "- [Fight](acceptance/fight.md)\n- [Move](<acceptance/move.md#rows>)\n"
		local function from(text: string, path: string?): Checklist.Index
			return { path = path or "ACCEPTANCE.md", text = text, read = read }
		end
		local rows = Checklist.ledger(from(index))
		local seen: { string } = {}
		for _, found in rows do
			table.insert(seen, ("%s %s:%d"):format(found.id, found.file or "", found.line or 0))
		end
		test.expect(seen)
			:toEqual({ "F-01 acceptance/fight.md:3", "M-01 acceptance/move.md:5", "M-02 acceptance/move.md:6" })
		test.expect(Checklist.lines("ACCEPTANCE.md", rows)):toEqual({
			"acceptance/fight.md: 1 rows, pass 0, source-pass 1, partial 0, fail 0, unmeasured 0, without scenario 0",
			"acceptance/move.md: 2 rows, pass 1, source-pass 0, partial 0, fail 1, unmeasured 0, without scenario 1",
			"ACCEPTANCE.md: 3 rows, pass 1, source-pass 1, partial 0, fail 1, unmeasured 0, without scenario 1",
		})
		local nested = Checklist.ledger(from("[A](../docs/./ledger/a.md#top)\n", "docs/ACCEPTANCE.md"))
		test.expect(nested[1].file):toBe("docs/ledger/a.md")
		local linked = "| P-01 | [Walk](design/missing.md) | 3 steps | walk | fail |\n"
		local single = Checklist.ledger(from(guide .. header .. linked))
		test.expect(Checklist.lines("ACCEPTANCE.md", single)):toEqual({
			"ACCEPTANCE.md: 1 rows, pass 0, source-pass 0, partial 0, fail 1, unmeasured 0, without scenario 0",
		})
		test.expect(Checklist.lines("ACCEPTANCE.md", Checklist.ledger(header .. linked)))
			:toEqual(Checklist.lines("ACCEPTANCE.md", single))
		local function refusal(text: string): string
			local ok, problem = pcall(Checklist.ledger, from(text))
			test.expect(ok):toBe(false)
			return tostring(problem)
		end
		test.expect(refusal(index .. "- [Gone](acceptance/gone.md)\n"))
			:toBe("ACCEPTANCE.md:7: links to acceptance/gone.md, which does not resolve")
		test.expect(refusal("[Notes](notes.md)\n"))
			:toBe("ACCEPTANCE.md:1: links to notes.md, which has no ledger table")
		test.expect(refusal(index .. "- [Fight again](acceptance/fight.md)\n"))
			:toBe("acceptance/fight.md:3: F-01 repeats acceptance/fight.md:3")
		files["acceptance/twin.md"] = header .. row("M-02", "run", "partial")
		test.expect(refusal(index .. "- [Twin](acceptance/twin.md)\n"))
			:toBe("acceptance/twin.md:3: M-02 repeats acceptance/move.md:6")
		files["acceptance/twin.md"] = header .. row("T-01", "run", "blocked")
		test.expect(refusal(index .. "- [Twin](acceptance/twin.md)\n"))
			:toBe("acceptance/twin.md:3: T-01 needs one of pass, source-pass, partial, fail, unmeasured")
		files["acceptance/twin.md"] = header .. row("T-01", "run", "pass: run 3")
		test.expect(
			refusal(index .. "- [Twin](acceptance/twin.md)\n"):find(
				"acceptance/twin.md:3: T-01 needs live run",
				1,
				true
			)
		)
			:toBe(1)
		files["acceptance/twin.md"] = header .. "| T-01 | fail |\n"
		test.expect(
			refusal(index .. "- [Twin](acceptance/twin.md)\n"):find("acceptance/twin.md:3: expected five", 1, true)
		)
			:toBe(1)
		test.expect(refusal(guide)):toBe("ACCEPTANCE.md:1: restore at least one acceptance row")
		files["../outside.md"] = header .. row("O-01", "run", "fail")
		test.expect(refusal("[Outside](../outside.md)\n"))
			:toBe("ACCEPTANCE.md:1: links to ../outside.md, which does not resolve")
		test.expect(
			refusal(header .. row("P-01", "walk", "passing")):find("ACCEPTANCE.md:3: P-01 needs one of", 1, true)
		)
			:toBe(1)
	end)

	test.it("maps features to acceptance rows by header name and reports each gap with its file and line", function()
		local ledgers: { Checklist.File } = {
			{ path = "acceptance/move.md", text = header .. row("P-01", "walk", proof) .. row("P-02", "jump", "fail") },
			{ path = "acceptance/fight.md", text = "# Fight\n\n" .. header .. row("F-01", "", "unmeasured") },
		}
		local index = table.concat({
			"# Feature map",
			"",
			"| Pillar | File |",
			"| --- | --- |",
			"| Fight | [fight](features/fight.md) |",
			"",
			"```",
			"| Feature | Acceptance rows |",
			"| --- | --- |",
			"| Example | P-77 |",
			"```",
			"",
			"| Feature | How a user reaches it | Main source | Owner | Acceptance rows | Covering check | Known issues |",
			"| :-- | --- | --- | --- | --- | --- | --- |",
			"| Walk | Stick | `src/walk.luau:12`, src/gait.luau | Ada | P-01, [P-02](ACCEPTANCE.md#rows) | `walk` | none |",
			"| Swim | Water | [path] | Bo | P-09 and P-010 | [scenario, check path or none] | [backlog link or none] |",
			"| Fly | Wings | src/fly.luau<br>none | Cy | none | New: fly | [open](BACKLOG.md#fly) |",
		}, "\n")
		local pillar = table.concat({
			"| Feature | Main source | Acceptance rows | Covering check |",
			"| --- | --- | --- | --- |",
			"| Strike | [strike](../src/strike.luau) | | [spec](../specs/strike.verify.luau) |",
			"| Block | `src/block.luau` | P-01 | none |",
		}, "\n")
		local present: { [string]: boolean } = {
			["src/walk.luau"] = true,
			["src/gait.luau"] = true,
			["src/strike.luau"] = true,
			["ACCEPTANCE.md"] = true,
		}
		local function exists(path: string): boolean
			return present[path] == true
		end
		local features: { Checklist.File } =
			{ { path = "FEATURES.md", text = index }, { path = "features/fight.md", text = pillar } }
		local map = Checklist.featureMap(ledgers, features, exists)
		local found: { string } = {}
		for _, finding in map.findings do
			table.insert(found, ("%s:%d: %s"):format(finding.path, finding.line, finding.fact))
		end
		test.expect(found):toEqual({
			"FEATURES.md:16: cites P-09, which the ledger does not define",
			"FEATURES.md:16: cites P-010, which the ledger does not define",
			"FEATURES.md:17: links to BACKLOG.md#fly, which does not resolve",
			"FEATURES.md:17: Main source names src/fly.luau, which does not exist",
			"features/fight.md:3: links to ../specs/strike.verify.luau, which does not resolve",
			"features/fight.md:4: Main source names src/block.luau, which does not exist",
			"acceptance/fight.md:5: F-01 appears in no feature row",
		})
		test.expect(Checklist.featureLine("feature map", map))
			:toBe("feature map: 5 features, without scenario 3, findings 7")
		present["BACKLOG.md"], present["src/fly.luau"], present["src/block.luau"] = true, true, true
		present["specs/strike.verify.luau"] = true
		features[2].text = pillar:gsub("| | %[spec%]", "| F-01 | [spec]")
		features[1].text = index:gsub("P%-09 and P%-010", "P-02")
		test.expect(Checklist.featureMap(ledgers, features, exists).findings):toEqual({})

		local custom: Checklist.FeatureColumns =
			{ id = "C%d%-%u%u%-%d+", acceptance = "checklist", check = "Scenario", paths = { "Source", "Spec" } }
		local other = Checklist.featureMap({ { path = "docs/checklist.md", text = text } }, {
			{
				path = "docs/FEATURES.md",
				text = "| Name | Source | Spec | Checklist | Scenario |\n| - | - | - | - | - |\n"
					.. "| Classes | src/classes.luau | none | C1-CO-01 C1-CO-02, C1-CO-03 | classes |\n"
					.. "| Ring | `src/ring.luau` | specs/ring.luau | C1-CO-04; C1-CO-05; C1-CO-06 | |\n",
			},
		}, exists, custom)
		test.expect(other.findings):toEqual({
			{ path = "docs/FEATURES.md", line = 3, fact = "Source names src/classes.luau, which does not exist" },
			{ path = "docs/FEATURES.md", line = 4, fact = "cites C1-CO-06, which the ledger does not define" },
			{ path = "docs/FEATURES.md", line = 4, fact = "Source names src/ring.luau, which does not exist" },
			{ path = "docs/FEATURES.md", line = 4, fact = "Spec names specs/ring.luau, which does not exist" },
		})
		test.expect({ other.features, other.unscripted }):toEqual({ 2, 1 })
		local outside = Checklist.featureMap(ledgers, {
			{
				path = "FEATURES.md",
				text = "| Main source | Acceptance rows |\n| --- | --- |\n| ../kept.luau, [up](../kept.md) | P-01 P-02 F-01 |\n",
			},
		}, function()
			return true
		end)
		test.expect(outside.findings):toEqual({
			{ path = "FEATURES.md", line = 3, fact = "links to ../kept.md, which does not resolve" },
			{ path = "FEATURES.md", line = 3, fact = "Main source names ../kept.luau, which does not exist" },
		})
		test.expect(Checklist.featureMap(ledgers, features, exists, custom).findings):toEqual({
			{ path = "acceptance/move.md", line = 1, fact = "no row ID matches C%d%-%u%u%-%d+" },
		})
	end)

	test.describe("cited checks", function()
		local registrations: { Checklist.Registration } = {
			{ files = "^scenarios/(.+)%.luau$", runner = "lute run tools/scenario.luau" },
			{
				files = "^specs/.*%.luau$",
				calls = { ".it(", ":check(" },
				runner = "lute run tools/check.luau",
				reached = function(path)
					return path ~= "specs/orphan.luau"
				end,
			},
			{
				files = "%.routes$",
				names = function(file)
					return file.text:split(" ")
				end,
				runner = "replay",
			},
		}
		local files: { Checklist.File } = {
			{ path = "scenarios/walk.luau", text = "return {}\n" },
			{
				path = "specs/move.luau",
				text = '-- test.it("commented", run)\nlocal text = \'test.it("quoted", run)\'\ntest.it("turns", run)\nprobe:check(\'stops\', 3)\ntest.it("a" .. b, run)\n',
			},
			{ path = "specs/orphan.luau", text = 'test.it("floats", run)\ntest.it("turns", run)\n' },
			{ path = "town.routes", text = "gate market" },
			{ path = "notes/idea.md", text = "ghost turns stops\n" },
		}
		local known = Checklist.evaluators(files, registrations)
		local function cited(id: string, scenario: string, status: string): Checklist.Row
			return Checklist.rows(("| %s | Walk | %s | %s |"):format(id, scenario, status), "%u%-%d+", "ledger.md")[1]
		end

		test.it("resolves a name to the code that registers it, never to a comment, a string or prose", function()
			local names: { string } = {}
			for name in known do
				table.insert(names, name)
			end
			table.sort(names)
			test.expect(names):toEqual({ "floats", "gate", "market", "stops", "turns", "walk" })
			test.expect(known.turns)
				:toEqual({ path = "specs/move.luau", line = 3, runner = "lute run tools/check.luau" })
			test.expect(known.floats):toEqual({ path = "specs/orphan.luau", line = 1 })
			test.expect(known.gate.runner):toBe("replay")
			test.expect(Checklist.citations("`walk`, `turns`; new: `fly`")):toEqual({ "walk", "turns" })
			test.expect(Checklist.citations("walk, combat/turns")):toEqual({ "walk", "combat/turns" })
			test.expect(Checklist.citations("walk through the town")):toEqual({})
			test.expect(Checklist.citations("`new: fly`")):toEqual({})
		end)

		test.it(
			"refuses a passing row whose names do not all run, are not all built or whose status is mixed",
			function()
				local rows = {
					cited("P-1", "`walk`, `turns`", "pass (0 failed)"),
					cited("P-2", "`walk`, `ghost`", "pass"),
					cited("P-3", "`floats`", "pass"),
					cited("P-4", "`walk`; new: `fly`", "pass"),
					cited("P-5", "`walk`", "pass on desktop, phone unmeasured"),
					cited("P-6", "", "pass"),
				}
				test.expect(Checklist.pins(rows, known, 3)):toEqual({
					rows = 6,
					unpinned = 3,
					baseline = 3,
					findings = {
						{ path = "ledger.md", line = 1, fact = "P-2 passes but cites ghost, which nothing evaluates" },
						{
							path = "ledger.md",
							line = 1,
							fact = "P-3 passes but cites floats, which specs/orphan.luau:1 defines and nothing runs",
						},
						{
							path = "ledger.md",
							line = 1,
							fact = "P-4 passes but still lists a new: scenario that is not built",
						},
						{
							path = "ledger.md",
							line = 1,
							fact = "P-5 passes but has a passing status that also names a failure or a gap",
						},
						{ path = "ledger.md", line = 1, fact = "P-6 passes but names no scenario or check" },
					},
				})
			end
		)

		test.it("reads only the first word of a status that is not pass, after any marks", function()
			local function facts(status: string): number
				local rows = Checklist.rows(("| P-1 | Walk | `walk` | %s |\n"):format(status), "P%-%d+", "ledger.md")
				test.expect(#rows):toBe(1)
				return #Checklist.pins(rows, known, 0).findings
			end
			for _, status in
				{
					"not passed yet",
					"blocked: bypass needed",
					"open, phone passed",
					"needs a passing run",
					"⏳ waiting for the pass",
					"[ ] passport check missing",
					"open ✅ on desktop",
				}
			do
				test.expect(facts(status)):toBe(0)
			end
			for _, status in { "Passed", "**passing** on phone", "✅ passes", "✅", "[x] pass", "- pass" } do
				test.expect(facts(status)):toBe(1)
			end
		end)

		test.it("lets open rows wait for a check and never lets their count rise", function()
			local rows = {
				cited("P-1", "`walk`", "partial"),
				cited("P-2", "new: `fly`", "unmeasured"),
				cited("P-3", "`ghost`", "fail"),
			}
			test.expect(Checklist.pins(rows, known, 2).findings):toEqual({})
			test.expect(Checklist.pins(rows, known, 1).findings):toEqual({
				{
					path = "ledger.md",
					line = 1,
					fact = "2 rows cite nothing that runs, above the baseline 1: P-2, P-3",
				},
			})
			test.expect(Checklist.pinLine("pins", Checklist.pins(rows, known, 5)))
				:toBe("pins: 2 of 3 rows cite nothing that runs, baseline 5, findings 0")
			test.expect(pcall(Checklist.pins, rows, known, -1)):toBe(false)
		end)
	end)
end
