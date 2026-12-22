--!strict

local Bdd = require("@verify/src/bdd")
local Pins = require("../extensions/roblox/ecosystem/pins")
local Repin = require("./lib/repin")
local Verify = require("@verify/src/core")
local Temporary = require("@verify/src/checks").temporaryDirectory
local fs = require("@std/fs")
local process = require("@std/process")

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
		local change: Repin.Change = { name = "verify", from = "v0.9.0", to = commit }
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

	test.it("rewrites a mount only at a name boundary", function()
		local change: Repin.Change = { name = "compose", from = "v0.8.12", to = "v0.9.0" }
		local text =
			'a = "./.lpm/compose@v0.8.12"\nb = "./.lpm/mycompose@v0.8.12"\nc = "x-compose@v0.8.12"\ncompose@v0.8.12'
		local rewritten, count = Repin.rewrite(text, change)
		expect(count):toBe(2)
		expect(rewritten):toBe(
			'a = "./.lpm/compose@v0.9.0"\nb = "./.lpm/mycompose@v0.8.12"\nc = "x-compose@v0.8.12"\ncompose@v0.9.0'
		)
	end)

	test.it("moves only tag pins to the latest release and keeps a commit pin unless it is named", function()
		local current = {
			play = { source = "p", rev = "v1.0.0" },
			execute = { source = "e", rev = commit },
			verify = { source = "v", rev = "v0.9.0" },
		}
		local listings = {
			play = "1\trefs/tags/v1.1.0\n",
			execute = "1\trefs/tags/v0.5.0\n",
			verify = "1\trefs/heads/main\n",
		}
		expect(Repin.latestFor(current, listings, {})):toEqual({ play = "v1.1.0", verify = "v0.9.0" })
		expect(Repin.latestFor(current, listings, { execute = "v0.5.0", play = "v1.0.5" })):toEqual({
			execute = "v0.5.0",
			play = "v1.0.5",
			verify = "v0.9.0",
		})
	end)

	test.it("makes a shared dependency follow the package that declares it", function()
		local current = {
			compose = { source = "c", rev = "v0.8.0" },
			facet = { source = "f", rev = "v1.0.0" },
			play = { source = "p", rev = "v2.0.0" },
		}
		local leader = [[
return { package = {
	dependencies = { compose = { source = "c", rev = "v0.8.5" }, absent = { source = "a", rev = "v9.0.0" } },
	dev_dependencies = { play = { source = "p", rev = "v0.0.1" } },
} }
]]
		local declared = { facet = Repin.declares(leader) }
		expect(declared.facet.play):toBe(nil)
		expect(Repin.declares("return { package = { dev_dependencies = {} } }")):toEqual({})
		local resolved = assert(Repin.follow(current, { compose = "v0.9.9", facet = "v1.1.0" }, {}, declared))
		expect(resolved):toEqual({ compose = "v0.8.5", facet = "v1.1.0" })
		expect(assert(Repin.follow(current, { play = "v2.1.0" }, {}, declared))):toEqual({
			compose = "v0.8.5",
			play = "v2.1.0",
		})
		local refused, conflict = Repin.follow(current, { compose = "v0.9.9" }, { compose = "v0.9.9" }, declared)
		expect(refused):toBe(nil)
		expect(conflict):toBe("compose=v0.9.9 conflicts with facet v1.0.0, which declares compose v0.8.5")
		local rival = { compose = { source = "c", rev = "v0.7.0" } }
		local none, split = Repin.follow(current, { play = "v2.1.0" }, {}, { facet = declared.facet, play = rival })
		expect(none):toBe(nil)
		expect(split):toBe(
			"facet and play declare different revisions of compose (v0.8.5 and v0.7.0); pin releases that agree"
		)
		local agreed = { facet = declared.facet, play = { compose = { source = "c", rev = "v0.8.5" } } }
		expect(assert(Repin.follow(current, {}, {}, agreed))):toEqual({ compose = "v0.8.5" })
		expect(assert(Repin.follow(current, { compose = "v0.8.5" }, { compose = "v0.8.5" }, declared))):toEqual({
			compose = "v0.8.5",
		})
	end)

	test.it("refuses a revision the remote does not hold before anything is written", function()
		local asked: { string } = {}
		local function fetch(source: string, ref: string): string?
			table.insert(asked, source .. " " .. ref)
			return if ref == "refs/tags/v1.0.0" or ref == commit then "manifest" else nil
		end
		expect((Repin.exists("src", "v1.0.0", fetch))):toBe("manifest")
		expect((Repin.exists("src", commit, fetch))):toBe("manifest")
		local missing, problem = Repin.exists("src", "v9.9.9", fetch)
		expect(missing):toBe(nil)
		expect(problem):toBe("src has no v9.9.9")
		local _, invalid = Repin.exists("src", "main", fetch)
		expect(invalid):toBe("main is not a release tag or a full commit")
		expect(asked):toEqual({ "src refs/tags/v1.0.0", "src " .. commit, "src refs/tags/v9.9.9" })
	end)

	test.it("resolves a tag to the commit it names, through an annotated tag", function()
		local listing = "aaa1\trefs/tags/v1.0.0\nbbb2\trefs/tags/v1.0.0^{}\nccc3\trefs/tags/v1.0.1\n"
		expect(Repin.tagCommit(listing, "v1.0.0")):toBe("bbb2")
		expect(Repin.tagCommit(listing, "v1.0.1")):toBe("ccc3")
		expect(Repin.tagCommit(listing, "v1.0")):toBe(nil)
	end)

	test.it("tells a pin that is behind from a tag that moved", function()
		local listing = "aaa1\trefs/tags/v1.0.0\nbbb2\trefs/tags/v1.1.0\n"
		local pin: Repin.Recorded = { source = "src", rev = "v1.0.0", commit = "aaa1" }
		expect((Repin.audit(pin, listing, false))):toEqual({
			rev = "v1.0.0",
			commit = "aaa1",
			behind = false,
			moved = false,
		})
		expect((Repin.audit(pin, listing, true))):toEqual({
			rev = "v1.1.0",
			commit = "bbb2",
			behind = true,
			moved = false,
		})
		local retagged: Repin.Recorded = { source = "src", rev = "v1.0.0", commit = "ccc3" }
		expect((Repin.audit(retagged, listing, true))):toEqual({
			rev = "v1.1.0",
			commit = "bbb2",
			behind = true,
			moved = true,
		})
		local follower = { source = "src", rev = "v1.0.0", commit = "aaa1", follows = "leader" }
		expect(assert(Repin.audit(follower, listing, true)).behind):toBe(false)
		local gone, problem = Repin.audit({ source = "src", rev = "v0.9.0", commit = "x" }, listing, true)
		expect(gone):toBe(nil)
		expect(problem):toBe("src has no tag v0.9.0")
	end)

	test.it("keeps the scaffold's Verify pin equal to this repository's own pin", function()
		local own = Repin.pins(fs.readFileToString("pkg.luau"))
		expect(Pins.verify.rev):toBe(own.verify.rev)
		local shipped = Repin.pins(fs.readFileToString("extensions/roblox/ecosystem/pins.luau"))
		for name, pin in Pins do
			expect(shipped[name].rev):toBe(pin.rev)
			expect(Repin.valid(pin.rev)):toBe(true)
			expect(#pin.commit == 40 and Repin.valid(pin.commit)):toBe(true)
			expect(pin.follows == nil or Pins[pin.follows] ~= nil):toBe(true)
		end
	end)

	test.it("moves a recorded commit with its tag and refuses to leave a stale one", function()
		local text = [[
return {
	play = { source = "https://github.com/example/play", rev = "v1.0.0", commit = "OLD" },
	other = { source = "https://github.com/example/other", rev = "v1.0.0", commit = "OLD" },
}
]]
		local old = string.rep("b", 40)
		text = text:gsub("OLD", old)
		local change: Repin.Change = { name = "play", from = "v1.0.0", to = "v1.1.0", commit = commit }
		local rewritten, count = Repin.rewrite(text, change)
		expect(count):toBe(2)
		expect(rewritten):toBe((text:gsub('"v1.0.0", commit = "b+"', '"v1.1.0", commit = "' .. commit .. '"', 1)))
		expect((Repin.rewrite(text, { name = "play", from = "v1.0.0", to = commit }))):toContain(
			('rev = "%s", commit = "%s"'):format(commit, commit)
		)
		local unresolved: Repin.Change = { name = "play", from = "v1.0.0", to = "v1.1.0" }
		local ok, problem = pcall(Repin.rewrite, text, unresolved, nil)
		expect(ok):toBe(false)
		expect(problem):toBe("play records the commit of v1.0.0, and v1.1.0 did not resolve to one")
	end)

	test.it("repins a project and its recorded commits from the remote, or writes nothing", function()
		Temporary.run(Temporary.root(), "repin-command", function(root)
			local function git(cwd: string, ...: string): string
				local result = process.run({ "git", "-c", "user.name=f", "-c", "user.email=f@example.invalid", ... }, {
					cwd = cwd,
				})
				assert(result.ok, result.stderr)
				return (result.stdout:gsub("%s+$", ""))
			end
			local remote, project = root .. "/play", root .. "/project"
			fs.createDirectory(remote)
			fs.createDirectory(project .. "/data", { makeParents = true })
			git(remote, "init", "-q")
			fs.writeStringToFile(remote .. "/pkg.luau", "return { package = {} }\n")
			git(remote, "add", ".")
			git(remote, "commit", "-q", "-m", "one")
			git(remote, "tag", "v1.0.0")
			local old = git(remote, "rev-parse", "HEAD")
			git(remote, "commit", "-q", "--allow-empty", "-m", "two")
			git(remote, "tag", "-a", "v1.1.0", "-m", "two")
			local new = git(remote, "rev-parse", "HEAD")
			git(project, "init", "-q")
			local function state(source: string, rev: string, named: string)
				local pin = ('play = { sourceKind = "github", source = "%s", rev = "%s"'):format(source, rev)
				return "return { package = { dependencies = { " .. pin .. " } } } }\n",
					"return { " .. pin .. ', commit = "' .. named .. '" } }\n'
			end
			local function run(source: string): (process.ProcessResult, string, string)
				local manifestText, recorded = state(source, "v1.0.0", old)
				fs.writeStringToFile(project .. "/pkg.luau", manifestText)
				fs.writeStringToFile(project .. "/data/pins.luau", recorded)
				local result = process.run({
					tostring(process.execPath()),
					"run",
					tostring(process.cwd()) .. "/tools/repin.luau",
					"play=v1.1.0",
				}, { cwd = project })
				return result,
					fs.readFileToString(project .. "/pkg.luau"),
					fs.readFileToString(project .. "/data/pins.luau")
			end
			local moved, manifestText, recorded = run(remote)
			expect(moved.stderr):toBe("")
			local wantedManifest, wantedRecord = state(remote, "v1.1.0", new)
			expect(manifestText):toBe(wantedManifest)
			expect(recorded):toBe(wantedRecord)
			local refused, kept, stale = run(root .. "/missing")
			expect(refused.ok):toBe(false)
			expect(refused.stdout .. refused.stderr):toContain(
				"repin: data/pins.luau: play records the commit of v1.0.0, and v1.1.0 did not resolve to one. Nothing was written."
			)
			local before, beforeRecord = state(root .. "/missing", "v1.0.0", old)
			expect({ kept, stale }):toEqual({ before, beforeRecord })
			return true
		end)
	end)
end
