--!strict

local Bdd = require("@verify/src/bdd")
local Pins = require("../extensions/roblox/ecosystem/pins")
local Repin = require("./lib/repin")
local Verify = require("@verify/src/core")
local fs = require("@std/fs")

local commit = string.rep("a", 40)
local manifest = [[
return {
	package = {
		dependencies = {
			play = { sourceKind = "github", source = "https://github.com/example/play", rev = "v1.2.3" },
		},
		dev_dependencies = {
			verify = {
				sourceKind = "github",
				source = "https://github.com/example/verify.git",
				rev = "v0.9.0",
			},
		},
	},
}
]]

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect

	test.it("picks the highest release tag and ignores other refs", function()
		local listing = table.concat({
			"1\trefs/tags/v0.9.0",
			"2\trefs/tags/v0.10.0",
			"3\trefs/tags/v0.10.0^{}",
			"4\trefs/tags/v0.2.11",
			"5\trefs/tags/v1.0.0-rc1",
			"6\trefs/tags/nightly",
			"7\trefs/heads/v9.9.9",
		}, "\n")
		expect(Repin.latest(listing)):toBe("v0.10.0")
		expect(Repin.latest("1\trefs/heads/main\n")):toBe(nil)
	end)

	test.it("reads one-line and multi-line pins and plans only real changes", function()
		local pins = Repin.pins(manifest)
		expect(pins.play.rev):toBe("v1.2.3")
		expect(pins.verify.source):toBe("https://github.com/example/verify.git")
		local changes = assert(Repin.plan(manifest, { play = "v1.2.3", verify = commit }))
		expect(#changes):toBe(1)
		expect(changes[1]):toEqual({ name = "verify", from = "v0.9.0", to = commit })
		local _, missing = Repin.plan(manifest, { compose = "v1.0.0" })
		expect(missing):toBe("pkg.luau pins no compose: add the dependency first")
		local _, invalid = Repin.plan(manifest, { play = "main" })
		expect(invalid):toBe("play=main is not a release tag or a full commit")
	end)

	test.it("rewrites the pin, its mounts and its pinned links and leaves neighbours alone", function()
		local change = { name = "verify", from = "v0.9.0", to = commit }
		local pinned, pins = Repin.rewrite(manifest, change)
		expect(pins):toBe(1)
		expect(Repin.pins(pinned).verify.rev):toBe(commit)
		expect(Repin.pins(pinned).play.rev):toBe("v1.2.3")
		local text = table.concat({
			'verify = "./.lpm/verify@v0.9.0",',
			'".lpm/verify@v0.9.0/src/checks/lint-rules/a.luau",',
			'other = "./.lpm/verify@v0.9.01",',
			'play = "./.lpm/play@v0.9.0",',
			"[history](https://github.com/example/verify/blob/v0.9.0/CHANGELOG.md)",
			"[other](https://github.com/example/play/blob/v0.9.0/CHANGELOG.md)",
		}, "\n")
		local rewritten, count = Repin.rewrite(text, change, "https://github.com/example/verify.git")
		expect(count):toBe(3)
		expect(rewritten):toBe(table.concat({
			'verify = "./.lpm/verify@' .. commit .. '",',
			'".lpm/verify@' .. commit .. '/src/checks/lint-rules/a.luau",',
			'other = "./.lpm/verify@v0.9.01",',
			'play = "./.lpm/play@v0.9.0",',
			"[history](https://github.com/example/verify/blob/" .. commit .. "/CHANGELOG.md)",
			"[other](https://github.com/example/play/blob/v0.9.0/CHANGELOG.md)",
		}, "\n"))
		local same, none = Repin.rewrite(text, { name = "verify", from = "v0.8.0", to = "v0.9.0" })
		expect(none):toBe(0)
		expect(same):toBe(text)
	end)

	test.it("keeps the scaffold's Verify pin equal to this repository's own pin", function()
		local own = Repin.pins(fs.readFileToString("pkg.luau"))
		expect(Pins.verify.rev):toBe(own.verify.rev)
		local shipped = Repin.pins(fs.readFileToString("extensions/roblox/ecosystem/pins.luau"))
		for name, pin in Pins do
			expect(shipped[name].rev):toBe(pin.rev)
			expect(Repin.valid(pin.rev)):toBe(true)
			expect(pin.follows == nil or Pins[pin.follows] ~= nil):toBe(true)
		end
	end)
end
