--!strict
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local BranchAge = require("./lib/branch-age")

local HOUR = 3600
local LIMITS: BranchAge.Limits = { limit = 6 * HOUR, warn = 5 * HOUR }
local REFS: BranchAge.Refs = { trunk = "trunk", remote = "upstream" }

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	test.describe("branch age", function()
		test.it("warns before the limit, breaks at it and lists younger branches plainly", function()
			local now = 100000
			local entries = {
				{ name = "work/young", createdAt = now - HOUR },
				{ name = "work/aging", createdAt = now - 5 * HOUR - 60 },
				{ name = "upstream/work/stale", createdAt = now - 6 * HOUR - 1 },
			}
			local items = BranchAge.items(entries, now, LIMITS)
			test.expect(items[1]):toEqual({ text = "branch work/young is 1.0 h old" })
			test.expect(items[2].kind):toBe("aging branch")
			test.expect(items[2].move):toBe("land it or delete it before it reaches 6 h")
			test.expect(items[3].broken):toBe(true)
			test.expect(items[3].kind):toBe("stale branch")
			test.expect(items[3].text):toBe("branch upstream/work/stale is 6.0 h old, past the 6 h limit")
			test.expect(BranchAge.stale(entries, now, LIMITS)):toEqual({ "upstream/work/stale" })
			test.expect(BranchAge.items(entries, now, { limit = 2 * HOUR })[2].kind):toBe("stale branch")
			test.expect(BranchAge.items({ entries[2] }, now, { limit = 12 * HOUR })[1].kind):toBeNil()
		end)

		test.it("dates local branches by reflog creation and remote ones by their oldest commit ahead", function()
			local outputs: { [string]: string } = {
				["for-each-ref refs/heads"] = "trunk\nwork/young\n",
				["for-each-ref refs/remotes/upstream"] = "upstream/HEAD\nupstream/trunk\nupstream/work/pushed\n",
				["reflog refs/heads/work/young"] = "refs/heads/work/young@{2000}\nrefs/heads/work/young@{1000}\n",
				["log upstream/trunk..upstream/work/pushed"] = "3000\n2500\n",
			}
			local function run(argv: { string }): string
				if argv[2] == "for-each-ref" then
					return outputs["for-each-ref " .. argv[4]] or ""
				elseif argv[2] == "reflog" then
					return outputs["reflog " .. argv[6]] or ""
				elseif argv[2] == "log" and argv[3] == "--format=%ct" then
					return outputs["log " .. argv[4]] or ""
				end
				return ""
			end
			test.expect(BranchAge.read(run, REFS)):toEqual({
				{ name = "work/young", createdAt = 1000 },
				{ name = "upstream/work/pushed", createdAt = 2500 },
			})
			test.expect(BranchAge.created(run, REFS, "work/young")):toBe(1000)
			test.expect(BranchAge.created(run, REFS, "work/missing")):toBeNil()
		end)

		test.it("lets detached checkouts live long but flags one the limit behind the trunk", function()
			local function run(argv: { string }): string
				if argv[2] == "worktree" then
					return "worktree /repo\nbranch refs/heads/trunk\n\nworktree /release/a\ndetached\n\nworktree /release/b\ndetached\n"
				elseif argv[2] == "-C" then
					return if argv[3] == "/release/a" then "98200\n" else "70000\n"
				end
				return "100000\n"
			end
			local checkouts = BranchAge.checkouts(run, REFS)
			test.expect(checkouts)
				:toEqual({ { path = "/release/a", behind = 1800 }, { path = "/release/b", behind = 30000 } })
			local items = BranchAge.checkoutItems(checkouts, LIMITS)
			test.expect(items[1]):toEqual({ text = "checkout /release/a is 0.5 h behind the trunk" })
			test.expect(items[2].broken):toBe(true)
			test.expect(items[2].kind):toBe("stale checkout")
			test.expect(BranchAge.checkouts(function()
				return ""
			end, REFS)):toEqual({})
		end)
	end)
end
