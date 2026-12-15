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
end
