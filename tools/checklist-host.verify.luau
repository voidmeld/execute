--!strict

local Bdd = require("@verify/src/bdd")
local Host = require("./lib/checklist-host")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Verify = require("@verify/src/core")
local fs = require("@std/fs")
local process = require("@std/process")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect
	local lute = tostring(process.execPath())
	local tools = tostring(process.cwd()) .. "/tools/"
	local header = "| ID | Requirement | Measure | Scenario | Status |\n| --- | --- | --- | --- | --- |\n"
	local function fixture(body: (
		root: string,
		write: (path: string, text: string) -> (),
		run: (...string) -> process.ProcessResult
	) -> ())
		Temporary.run(Temporary.root(), "checklist-host", function(root)
			local function write(path: string, text: string)
				local full = root .. "/" .. path
				fs.createDirectory(assert(full:match("^(.*)/")), { makeParents = true })
				fs.writeStringToFile(full, text)
			end
			body(root, write, function(...: string): process.ProcessResult
				return process.run({ lute, "run", ... }, { cwd = root })
			end)
			return true
		end)
	end

	test.it("checks an index and its optional pillar directory against a split ledger from any root", function()
		fixture(function(root, write, run)
			write("ACCEPTANCE.md", "# Ledger\n\n- [Move](acceptance/move.md)\n- [Fight](acceptance/fight.md)\n")
			write("acceptance/move.md", header .. "| P-01 | Walk | 3 steps | walk | fail |\n")
			write("acceptance/fight.md", header .. "| P-02 | Strike | 1 hit | new: strike | unmeasured |\n")
			local table = "| Feature | Main source | Acceptance rows | Covering check |\n| --- | --- | --- | --- |\n"
			write("FEATURES.md", "# Feature map\n\n" .. table .. "| Walk | `src/walk.luau` | P-01 | walk |\n")
			write("src/walk.luau", "return 1\n")
			local command = tools .. "check-features.luau"
			local rerun = ("Fix each finding, then rerun: lute run %s ACCEPTANCE.md FEATURES.md features/\n"):format(
				command
			)
			local unmapped = run(command, "ACCEPTANCE.md", "FEATURES.md", "features/")
			expect(unmapped.ok):toBe(false)
			expect(unmapped.stdout):toBe(
				"acceptance/fight.md:3: P-02 appears in no feature row\n"
					.. "feature map: 1 features, without scenario 0, findings 1\n"
					.. rerun
			)
			write("features/b-fight.md", table .. "| Strike | src/strike.luau | P-02 | none |\n")
			write("features/a-notes.md", "No rows yet.\n")
			write("features/skip.txt", table .. "| Skip | src/skip.luau | P-09 | none |\n")
			local broken = Host.featureMap(root, "ACCEPTANCE.md", { "FEATURES.md", "features/", "PILLARS.md" })
			expect(broken.findings):toEqual({
				{ path = "PILLARS.md", line = 1, fact = "does not exist" },
				{
					path = "features/b-fight.md",
					line = 3,
					fact = "Main source names src/strike.luau, which does not exist",
				},
			})
			write("src/strike.luau", "return 2\n")
			local passed = run(command, "ACCEPTANCE.md", "FEATURES.md", "features/")
			expect(passed.ok):toBe(true)
			expect(passed.stdout):toBe("feature map: 2 features, without scenario 1, findings 0\n")

			write("ACCEPTANCE.md", "# Ledger\n\n- [Move](acceptance/move.md)\n- [Gone](acceptance/gone.md)\n")
			local unresolved = run(command, "ACCEPTANCE.md", "FEATURES.md", "features/")
			expect(unresolved.ok):toBe(false)
			expect(unresolved.stdout):toBe(
				"ACCEPTANCE.md:4: links to acceptance/gone.md, which does not resolve\n" .. rerun
			)
			local absent = run(command, "LEDGER.md", "FEATURES.md")
			expect(absent.ok):toBe(false)
			expect(absent.stdout:find("LEDGER.md:1: does not exist\nLEDGER.md:1: no row ID matches ", 1, true)):toBe(1)
			expect(run(command, "ACCEPTANCE.md").ok):toBe(false)
		end)
	end)

	test.it("matches an adopter's own headers and identifiers from flags", function()
		fixture(function(_, write, run)
			write("docs/checklist.md", "| ID | Need | Status |\n| --- | --- | --- |\n| C1-CO-01 | Classes | pass |\n")
			write(
				"docs/FEATURES.md",
				"| Name | Where it lives | Checklist IDs | Proof |\n| --- | --- | --- | --- |\n"
					.. "| Classes | src/classes.luau | C1-CO-01, C1-CO-02 | [spec](../specs/classes.luau) |\n"
			)
			write("specs/classes.luau", "return 1\n")
			local result = run(
				tools .. "check-features.luau",
				"--id=C%d%-%u%u%-%d+",
				"--acceptance=Checklist IDs",
				"--check=Proof",
				"--path=Where it lives",
				"docs/checklist.md",
				"docs/FEATURES.md"
			)
			expect(result.ok):toBe(false)
			expect(result.stdout):toBe(
				"docs/FEATURES.md:3: cites C1-CO-02, which the ledger does not define\n"
					.. "docs/FEATURES.md:3: Where it lives names src/classes.luau, which does not exist\n"
					.. "feature map: 1 features, without scenario 0, findings 2\n"
					.. "Fix each finding, then rerun: lute run "
					.. tools
					.. "check-features.luau '--id=C%d%-%u%u%-%d+' '--acceptance=Checklist IDs' --check=Proof "
					.. "'--path=Where it lives' docs/checklist.md docs/FEATURES.md\n"
			)
		end)
	end)

	test.it("burns down a split ledger per file and names a broken link with the rerun command", function()
		fixture(function(_, write, run)
			local command = tools .. "checklist-burndown.luau"
			local rerun = ("Fix the ledger, then rerun: lute run %s --check ACCEPTANCE.md\n"):format(command)
			local single = header .. "| P-01 | Walk | 3 steps | walk | fail |\n"
			write("ACCEPTANCE.md", single)
			local total =
				"ACCEPTANCE.md: 2 rows, pass 0, source-pass 0, partial 0, fail 1, unmeasured 1, without scenario 1\n"
			local one = run(command, "--check", "ACCEPTANCE.md")
			expect(one.stdout):toBe(
				"ACCEPTANCE.md: 1 rows, pass 0, source-pass 0, partial 0, fail 1, unmeasured 0, without scenario 0\n"
			)
			write("acceptance/move.md", single)
			write("acceptance/fight.md", header .. "| P-02 | Strike | 1 hit | new: strike | unmeasured |\n")
			write("ACCEPTANCE.md", "# Ledger\n\n1. [Fight](acceptance/fight.md)\n2. [Move](acceptance/move.md)\n")
			local split = run(command, "--check", "ACCEPTANCE.md")
			expect(split.ok):toBe(true)
			expect(split.stdout):toBe(
				"acceptance/fight.md: 1 rows, pass 0, source-pass 0, partial 0, fail 0, unmeasured 1, without scenario 1\n"
					.. "acceptance/move.md: 1 rows, pass 0, source-pass 0, partial 0, fail 1, unmeasured 0, without scenario 0\n"
					.. total
			)
			write("notes.md", "No table.\n")
			write("ACCEPTANCE.md", "# Ledger\n\n1. [Fight](acceptance/fight.md)\n2. [Notes](notes.md)\n")
			local empty = run(command, "--check", "ACCEPTANCE.md")
			expect(empty.ok):toBe(false)
			expect(empty.stdout):toBe("ACCEPTANCE.md:4: links to notes.md, which has no ledger table\n" .. rerun)
			write("ACCEPTANCE.md", "# Ledger\n\n1. [Fight](acceptance/fight.md)\n2. [Gone](acceptance/gone.md)\n")
			local gone = run(command, "--check", "ACCEPTANCE.md")
			expect(gone.ok):toBe(false)
			expect(gone.stdout):toBe("ACCEPTANCE.md:4: links to acceptance/gone.md, which does not resolve\n" .. rerun)
		end)
	end)

	test.it("pins a ledger to the working tree's registered checks and only lowers the baseline", function()
		fixture(function(root, write)
			assert(process.run({ "git", "init", "-q", root }).ok)
			write(
				"ACCEPTANCE.md",
				header .. "| P-01 | Walk | 3 steps | walk | fail |\n| P-02 | Run | 3 steps | run | fail |\n"
			)
			write("scenarios/walk.luau", "return {}\n")
			local policy: Host.PinPolicy = {
				ledger = "ACCEPTANCE.md",
				registrations = { { files = "^scenarios/(.+)%.luau$", runner = "play" } },
				baseline = "pins.txt",
			}
			expect(Host.pins(root, policy, true, "again")):toBe(1)
			expect(fs.exists(root .. "/pins.txt")):toBe(false)
			write("pins.txt", "2\n")
			expect(Host.pins(root, policy, false, "again")):toBe(0)
			expect(fs.readFileToString(root .. "/pins.txt")):toBe("2\n")
			expect(Host.pins(root, policy, true, "again")):toBe(0)
			expect(fs.readFileToString(root .. "/pins.txt")):toBe("1\n")
			fs.remove(root .. "/scenarios/walk.luau")
			expect(Host.pins(root, policy, true, "again")):toBe(1)
			expect(fs.readFileToString(root .. "/pins.txt")):toBe("1\n")
			write("scenarios/walk.luau", "return {}\n")
			write("pins.txt", "many\n")
			expect(Host.pins(root, policy, true, "again")):toBe(1)
			write("pins.txt", "0\n")
			write("checklist.md", "| C-1 | Walk | `walk` | pass |\n")
			policy.ledger, policy.idPattern = "checklist.md", "%u%-%d+"
			expect(Host.pins(root, policy, false, "again")):toBe(0)
			for _, status in { "passed", "**pass**", "✅ pass", "✅", "[x] pass" } do
				write("checklist.md", ("| C-1 | Walk | `walk` | %s |\n"):format(status))
				expect(Host.pins(root, policy, false, "again")):toBe(1)
			end
			write("checklist.md", "| C-1 | Walk | `walk` | open |\n")
			expect(Host.pins(root, policy, false, "again")):toBe(0)
			policy.idPattern = "none"
			expect(Host.pins(root, policy, false, "again")):toBe(1)
		end)
	end)
end
