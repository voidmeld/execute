--!strict
local fs = require("@std/fs")
local Bdd = require("@verify/src/bdd")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Verify = require("@verify/src/core")
local Destination = require("./lib/markdown-destination")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("Markdown destination anchors", function()
		it("resolves explicit HTML anchors beside headings and ignores examples", function()
			Temporary.run(Temporary.root(), "anchors", function(root)
				local page = root .. "/page.md"
				local cache: { [string]: { [string]: boolean } } = {}
				fs.writeStringToFile(
					page,
					table.concat({
						'# <a id="Start"></a>First steps',
						"<a class='x' name='legacy-name'></a> <A ID = \"upper\">text</A>",
						'`<a id="inline"></a>` <!-- <a id="hidden"></a> --> <a data-id="data"></a> <abbr id="other">',
						"```html",
						'<a id="fenced"></a>',
						"```",
					}, "\n")
				)
				local function resolves(fragment: string): boolean
					return (
						pcall(Destination.check, page, "#" .. fragment, cache, function()
							return true
						end)
					)
				end
				for _, fragment in { "start", "Start", "first-steps", "legacy-name", "upper" } do
					expect(fragment .. tostring(resolves(fragment))):toBe(fragment .. "true")
				end
				for _, fragment in { "inline", "hidden", "data", "other", "fenced", "missing" } do
					expect(fragment .. tostring(resolves(fragment))):toBe(fragment .. "false")
				end
				return true
			end)
		end)
	end)
end
