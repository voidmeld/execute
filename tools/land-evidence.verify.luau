--!strict

local Bdd = require("@verify/src/bdd")
local Evidence = require("./lib/land-evidence")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Verify = require("@verify/src/core")
local fs = require("@std/fs")

local policy: Evidence.Policy = {
	reports = "reports",
	folder = "captures",
	branchPrefix = "review/",
	upstream = "origin/trunk",
	visible = { "^app/" },
	interface = { "^panels/", "^designs/" },
	motion = { "^sequences/" },
	exclude = { "%.spec%.lua$", "%.md$" },
	devices = { "tablet", "wide" },
	interfaceDevices = { "handheld_tall", "tv" },
	reviews = { "Focus", "Contrast" },
	motionWords = { "animat", "camera", "zoom in" },
	dataFields = { "^panels/.*%.luau$" },
}
local basic = { "one.TABLET.PNG", "wide.jpeg" }
local full = { "tablet.png", "view-wide.jpg", "handheld-tall.png", "tv_1.png" }
local summary = "Verdict: ready\nCommits: a\nChecks: spec 0\nFrames: attached\nUnproven: none\nNext: review\n"
local reviews = "Focus: passed\nContrast: passed\n"
local tooling = summary:gsub("attached", "none (tooling-only: lint configuration)")
local wording = summary:gsub("attached", 'none (text-only: "Start here")')

local function check(path: string, report: string, files: { string }, diff: string?): string?
	return Evidence.problem(policy, report, { path }, function(paths)
		assert(paths[1] == path)
		return diff or ""
	end, function()
		return files
	end, "captures/work")
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect

	test.it("requires independent labeled frames and both interface results within eight lines", function()
		local path = "designs/card.json"
		expect(check("app/view.lua", summary, basic)):toBeNil()
		expect(check(path, tooling .. reviews, basic)):toContain("handheld tall frame and tv frame")
		expect(
			check(path, wording .. reviews, { "tablet.jpg", "wide_tv.png", "extra-wide.png", "handheld_talltv.jpg" })
		):toContain("handheld tall frame and tv frame")
		for _, suffix in { "", "Focus:   \n", "Contrast: ok\n\nFocus: late\n" } do
			expect(check(path, summary .. suffix, full)):toContain("Focus:")
		end
		expect(check(path, summary .. "Focus: ok\n", full)):toContain("Contrast:")
		expect(check(path, summary .. reviews, full)):toBeNil()
	end)

	test.it("checks motion paths and changed lines including deletions without scanning diff headers", function()
		for _, path in { "sequences/one.json", "app/Camera.lua", "app/zoom-in.xml" } do
			expect(check(path, summary, basic)):toContain("motion clip")
			for _, name in { "demo.mov", "demo.MP4" } do
				expect(check(path, summary, { basic[1], basic[2], name })):toBeNil()
			end
		end
		local header = "diff --git a/Camera b/Camera\n--- a/Camera\n+++ b/Camera\n@@ -1 +1 @@\n"
		expect(check("app/a", summary, basic, header .. " animation\n+plain")):toBeNil()
		for _, line in { "-animation", "+zoomIn", "+-- camera", "+++ camera" } do
			expect(check("app/a", summary, basic, header .. line)):toContain("motion clip")
		end
		expect(check("app/Camera.spec.lua", summary, {})):toBeNil()
		expect(check("tools/Camera.lua", summary, {})):toBeNil()
	end)

	test.it("limits exceptions to explained claims and preserves frames for clip exceptions", function()
		local clip = "Clips: none (no motion value changed: name only)"
		local path = "app/Camera.lua"
		expect(check(path, summary .. clip, basic)):toBeNil()
		expect(check(path, summary .. clip, {})):toContain("tablet frame")
		expect(check(path, summary .. reviews .. clip, basic)):toContain("motion clip")
		expect(check(path, summary .. clip:gsub("name only", " "), basic)):toContain("motion clip")
		expect(check(path, wording, {})):toBeNil()
		expect(check(path, tooling, {})):toBeNil()
		expect(check(path, wording:gsub('"Start here"', "words"), {})):toContain("tablet frame")
	end)

	test.it("counts nested captures through the filesystem module or a narrow disk", function()
		Temporary.run(Temporary.root(), "nested-evidence", function(root)
			local nested = table.clone(policy)
			nested.folder = ".ops/evidence"
			nested.devices = { "desktop", "phone" }
			nested.interfaceDevices = {}
			local function run(argv: { string }, _cwd: string): string
				if argv[2] == "diff" then
					return "panels/home.json\0sequences/intro.json\0"
				end
				return if argv[2] == "--literal-pathspecs" then "" else "abc\n"
			end
			local report = summary .. reviews
			fs.createDirectory(root .. "/reports")
			fs.writeStringToFile(root .. "/reports/demo.txt", report)
			local lane = root .. "/.ops/evidence/demo"
			local function capture(path: string, bytes: string)
				local folder = assert((lane .. "/" .. path):match("^(.*)/[^/]+$"))
				fs.createDirectory(folder, { makeParents = true })
				fs.writeStringToFile(lane .. "/" .. path, bytes)
			end
			local function refusal(disk: Evidence.Disk): string
				local ok, problem = pcall(Evidence.report(nested, run, disk), root, "demo")
				expect(ok):toBe(false)
				return tostring(problem)
			end
			capture("desktop/checkpoints/01.jpg", "frame")
			capture("phone/checkpoints/01.jpg", "")
			capture("phone/motion/clip.mp4", "")
			expect(refusal(fs)):toContain("missing phone frame and motion clip")
			capture("phone/checkpoints/01.jpg", "frame")
			capture("phone/motion/clip.mp4", "clip")
			expect(Evidence.report(nested, run, fs)(root, "demo")):toBe(report)
			local hidden: Evidence.Disk = {
				exists = fs.exists,
				type = fs.type,
				readFileToString = fs.readFileToString,
				metadata = fs.metadata,
				listDirectory = function(path: string): { fs.DirectoryEntry }
					local entries: { fs.DirectoryEntry } = {}
					for _, entry in fs.listDirectory(path) do
						if entry.name ~= "phone" then
							table.insert(entries, entry)
						end
					end
					return entries
				end,
			}
			expect(refusal(hidden)):toContain("missing phone frame and motion clip")
			return true
		end)
	end)

	test.it("only relaxes interface rules for opted-in nonvisual data fields", function()
		local header = "@@ -1 +1 @@\n"
		local fields = header .. "+itemId: string?,\n+itemId = state.itemId,"
		local path = "panels/row.luau"
		expect(check(path, tooling, {}, fields)):toBeNil()
		expect(check(path, wording, {}, fields)):toContain("tablet frame")
		expect(check(path, summary, basic, fields)):toBeNil()
		expect(check("designs/row.luau", tooling, {}, fields)):toContain("tv frame")
		for _, line in
			{ "+color = theme.main,", "-fontSize = style.size,", "+item = make()", "+Visible = state.active" }
		do
			expect(check(path, tooling, basic, header .. line)):toContain(path)
		end
	end)

	test.it("requires interface evidence for data fields in an excluded subtree", function()
		local fields = "@@ -1 +1 @@\n+objectiveId = row.objectiveId,"
		local strict = table.clone(policy)
		strict.interface = { "^ui/" }
		strict.dataFields = { "^ui/.*%.luau$" }
		local function land(path: string): string?
			return Evidence.problem(strict, tooling, { path }, function()
				return fields
			end, function()
				return {}
			end, "captures/work")
		end
		expect(land("ui/models/Row.luau")):toBeNil()
		expect(land("ui/designs/Panel.luau")):toBeNil()
		strict.dataFieldsExclude = { "^ui/designs/" }
		expect(land("ui/models/Row.luau")):toBeNil()
		expect(land("ui/designs/Panel.luau")):toContain("interface change in ui/designs/Panel.luau")
		expect(land("ui/designs/Panel.luau")):toContain("tv frame")
	end)

	test.describe("path and waiver policy", function()
		local function rules(change: (Evidence.Policy) -> ()): Evidence.Policy
			local own = table.clone(policy)
			change(own)
			return own
		end
		local function judge(own: Evidence.Policy, report: string, diffs: { [string]: string }, lane: string?): string?
			local paths: { string } = {}
			for path in diffs do
				table.insert(paths, path)
			end
			table.sort(paths)
			return Evidence.problem(own, report, paths, function(selected)
				local text: { string } = {}
				for _, path in selected do
					table.insert(text, diffs[path])
				end
				return table.concat(text)
			end, function()
				return {}
			end, "captures/work", lane)
		end

		test.it("does not count excluded paths as interface changes and still asks for visible evidence", function()
			local own = rules(function(value)
				value.interface = { "^panels/", "^app/" }
				value.interfaceExclude = { "^panels/tokens/", "^app/world/" }
			end)
			expect(judge(own, summary, { ["panels/tokens/color.luau"] = "" })):toBeNil()
			expect(judge(own, summary, { ["app/world/tree.luau"] = "" })):toBe(
				"visible evidence: missing tablet frame and wide frame in captures/work. Add the evidence and retry."
			)
			expect(judge(own, tooling, { ["app/world/tree.luau"] = "" })):toBeNil()
			expect(judge(own, tooling, { ["app/menu.luau"] = "", ["app/world/tree.luau"] = "" })):toContain(
				"interface change in app/menu.luau"
			)
		end)

		test.it("accepts only the waivers a project allows, on the paths and lanes it allows", function()
			local own = rules(function(value)
				value.waivers = {
					allow = { "tooling-only" },
					toolingExclude = { "^app/play/" },
					refusedLanes = { "%-strict$" },
				}
			end)
			local tools = { ["app/build.luau"] = "" }
			expect(judge(own, tooling, tools, "lane")):toBeNil()
			expect(judge(own, wording, tools, "lane")):toContain(
				"this project accepts no text-only waiver; missing tablet"
			)
			expect(judge(own, tooling, { ["app/build.luau"] = "", ["app/play/hit.luau"] = "" }, "lane")):toContain(
				"a tooling-only waiver does not cover app/play/hit.luau; missing tablet frame"
			)
			expect(judge(own, tooling, tools, "fix-strict")):toContain("lane fix-strict may not waive evidence")
			local clip = summary .. "Clips: none (no motion value changed: name only)"
			local moving = { ["sequences/one.luau"] = "" }
			expect(judge(own, clip, moving, "lane")).never:toContain("motion clip")
			expect(judge(own, clip, moving, "fix-strict")):toContain("motion clip")
			expect(pcall(judge, own, tooling, tools, nil)):toBe(false)
			own.waivers = { allow = {} }
			expect(judge(own, tooling, tools)):toContain("accepts no tooling-only waiver")
		end)

		test.it("limits a text-only waiver to changes inside quoted text when the project asks for it", function()
			local own = rules(function(value)
				value.motionWords = {}
				value.waivers = { textLiterals = true }
			end)
			local function covered(before: string, after: string, path: string?): boolean
				local diff = "diff --git a/x b/x\n--- a/x\n+++ b/x\n@@ -1 +1 @@ function\n"
				for line in before:gmatch("[^\n]+") do
					diff ..= "-" .. line .. "\n"
				end
				for line in after:gmatch("[^\n]+") do
					diff ..= "+" .. line .. "\n"
				end
				return judge(own, wording, { [path or "app/a.luau"] = diff }) == nil
			end
			local text: { [string]: string } = {
				['title = "Old"'] = 'title = "New -- now"',
				["title = 'It\\'s old'"] = "title = 'It\\'s new'",
				["title = `Old {count}`"] = "title = `New {count} left`",
				["title = [[Old]]"] = "title = [[New]]",
				['show("Old")'] = 'show(\n\t"A much longer line"\n)',
				['title = "Old" -- why'] = 'title = "New"',
			}
			for before, after in text do
				expect(covered(before, after)):toBe(true)
			end
			local code: { [string]: string } = {
				['title = "Old"'] = 'title = "New", color = red',
				['show("Old")'] = 'hide("New")',
				["title = `Old {count}`"] = "title = `New {total}`",
				["x = 'a\"b' .. one() .. 'c\"d'"] = "x = 'a\"b' .. two() .. 'c\"d'",
				['x = require("./old")'] = 'x = require("./new")',
				['image = "asset://1"'] = 'image = "asset://2"',
				["old text of a long string"] = "new text of a long string",
				['title = "Old'] = 'title = "New',
				['--[[ a ]] one("x")'] = '--[[ a ]] two("x")',
				['one("a")\ntwo("b")'] = 'two("a")\none("b")',
				['title = "Old"' .. "\n"] = "",
				["local a\nb = 1"] = "local ab = 1",
				["return a\n- 1"] = "return a1",
			}
			for before, after in code do
				expect(covered(before, after)):toBe(false)
			end
			expect(covered('a = "x" -- one', 'a = "x" -- two', "app/a.js")):toBe(false)
			expect(covered("a: 1\nb: 2", "a: 1 b: 2", "app/a.yml")):toBe(false)
			expect(judge(own, wording, { ["app/a.png"] = "Binary files a/x and b/x differ\n" })):toContain(
				"a text-only waiver does not cover app/a.png, which changes more than quoted text"
			)
			own.waivers = nil
			expect(covered("one()", "two()")):toBe(true)
		end)
	end)
end
