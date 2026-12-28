--!strict
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local Promotion = require("./lib/promotion")

local FIRST = string.rep("a", 40)
local SECOND = string.rep("b", 40)

type Fixture = { now: number, calls: number, revision: string?, problem: string? }

local function fixture(ttl: number?): (Fixture, () -> (string?, string?))
	local state: Fixture = { now = 100, calls = 0, revision = FIRST, problem = nil }
	local read = Promotion.cachedRemote(
		function(): (string?, string?)
			state.calls += 1
			return state.revision, state.problem
		end,
		ttl,
		function(): number
			return state.now
		end
	)
	return state, read
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local it, expect = test.it, test.expect

	it("reuses a remote revision until its lifetime has elapsed", function()
		for _, ttl in { 5, 30 } do
			local state, read = fixture(if ttl == 30 then nil else ttl)
			expect((read())):toBe(FIRST)
			state.revision = SECOND
			state.now += ttl - 1
			expect((read())):toBe(FIRST)
			expect(state.calls):toBe(1)
			state.now += 1
			expect((read())):toBe(SECOND)
			expect(state.calls):toBe(2)
			state.now += ttl - 1
			expect((read())):toBe(SECOND)
			expect(state.calls):toBe(2)
		end
	end)

	it("reads again after a missing revision or a reported problem", function()
		local state, read = fixture()
		state.revision, state.problem = nil, "unreachable"
		for calls = 1, 2 do
			local revision, problem = read()
			expect(revision):toBeNil()
			expect(problem):toBe("unreachable")
			expect(state.calls):toBe(calls)
		end
		state.revision = FIRST
		read()
		state.problem = nil
		local revision, problem = read()
		expect(revision):toBe(FIRST)
		expect(problem):toBeNil()
		expect(state.calls):toBe(4)
		read()
		expect(state.calls):toBe(4)
	end)

	it("drops an expired revision when the refresh fails or throws", function()
		local state, read = fixture(5)
		read()
		state.now += 5
		state.revision, state.problem = nil, "unreachable"
		expect((read())):toBeNil()
		state.now -= 1
		expect((read())):toBeNil()
		expect(state.calls):toBe(3)

		local calls = 0
		local throwing = Promotion.cachedRemote(
			function(): (string?, string?)
				calls += 1
				if calls == 1 then
					error("offline", 0)
				end
				return FIRST, nil
			end,
			5,
			function(): number
				return 0
			end
		)
		expect((pcall(throwing))):toBe(false)
		expect((throwing())):toBe(FIRST)
		expect(calls):toBe(2)
	end)

	it("refreshes when the clock moves backwards and rejects a negative lifetime", function()
		local state, read = fixture(5)
		read()
		state.now -= 1
		read()
		expect(state.calls):toBe(2)
		expect((pcall(fixture, -1))):toBe(false)
	end)

	it("uses the process clock and composes with a pinned remote", function()
		local calls = 0
		local read = Promotion.pinnedRemote(
			FIRST,
			Promotion.cachedRemote(function(): (string?, string?)
				calls += 1
				return SECOND, nil
			end),
			function(ancestor, descendant): boolean
				return ancestor == FIRST and descendant == SECOND
			end
		)
		expect((read())):toBe(FIRST)
		expect((read())):toBe(FIRST)
		expect(calls):toBe(1)
	end)
end
