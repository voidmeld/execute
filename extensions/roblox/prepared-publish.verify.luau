--!strict
local json = require("@std/json")
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local Files = require("../../tools/lib/ops-files")
local Prepared = require("./prepared-publish")

local ONE, TWO = string.rep("1", 40), string.rep("2", 40)
local CANONICAL = "journal/live.json"

type State = {
	files: { [string]: string },
	publishes: number,
	failure: string?,
	updateTime: string,
	online: boolean,
}

local policy: Prepared.Policy = {
	contract = "spec.publish.v1",
	target = {
		name = "live",
		universeId = "10",
		placeId = "20",
		root = true,
		paths = { buildOutput = "live.rbxl", projectFile = "live.project.json", identityFile = "identity.luau" },
	},
	receipt = CANONICAL,
	extension = "rbxl",
	digest = Files.sha256,
	preflightRefusal = function(value)
		return if value == "preflight_refused" then "operator_preflight_failed" else nil
	end,
	validDestination = function(value, universeId)
		if type(value) == "table" then
			for key, entry in value do
				if key == "universeId" then
					return entry == universeId
				end
			end
		end
		return false
	end,
	describeFailure = tostring,
	validIdentity = function(input)
		return input.identityBytes == "commit " .. input.commit
	end,
	fields = { operator = "release-seat" },
	validate = function(receipt)
		return receipt.operator == "release-seat"
	end,
}

local function fixture(): (State, Prepared.Host)
	local files: { [string]: string } = {}
	local state: State = {
		files = files,
		publishes = 0,
		updateTime = "2026-01-01T00:00:00Z",
		online = true,
	}
	local host: Prepared.Host = {
		read = function(path)
			return files[path]
		end,
		write = function(path, bytes)
			files[path] = bytes
		end,
		modified = function()
			return 1767225600
		end,
		key = function()
			return "spec-key"
		end,
		readPlace = function()
			assert(state.online, "offline")
			return { path = "universes/10/places/20", root = true, updateTime = state.updateTime }
		end,
		publish = function(): (string, unknown, unknown)
			state.publishes += 1
			if state.failure ~= nil then
				error(state.failure, 0)
			end
			return "7", { universeId = "10" }, { status = 200, versionNumber = 7 }
		end,
	}
	return state, host
end

local function input(state: State, commit: string, artifact: string): Prepared.Input
	local prepared: Prepared.Input = {
		commit = commit,
		artifact = artifact,
		projectBytes = "{}",
		identityBytes = "commit " .. commit,
	}
	state.files["live.rbxl"] = artifact
	state.files["live.project.json"] = prepared.projectBytes
	state.files["identity.luau"] = prepared.identityBytes
	return prepared
end

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local describe, it, expect = test.describe, test.it, test.expect
	describe("prepared publish", function()
		it("retains the artifact and intent, publishes once and returns the banked version", function()
			local state, host = fixture()
			local first = input(state, ONE, "place one")
			expect(Prepared.check(policy, host, first).reason):toBe("prepared")
			local outcome = Prepared.run(policy, host, first)
			expect(outcome.published):toBe(true)
			expect(outcome.version):toBe("7")
			expect(state.files["journal/live." .. ONE .. ".rbxl"]):toBe("place one")
			expect(state.files["journal/live." .. ONE .. ".pending.json"] ~= nil):toBe(true)
			local receipt = assert(Prepared.decode(policy, state.files[CANONICAL]))
			expect(receipt.status):toBe("PUBLISHED_AWAITING_PLAYER")
			local again = Prepared.run(policy, host, first)
			expect(again.published):toBe(true)
			expect(again.version):toBe("7")
			expect(state.publishes):toBe(1)
		end)

		it("accepts a changed release and refuses unchanged or altered bytes", function()
			local state, host = fixture()
			Prepared.run(policy, host, input(state, ONE, "place one"))
			expect(Prepared.run(policy, host, input(state, TWO, "place one")).reason):toBe("unchanged_artifact")
			expect(Prepared.run(policy, host, input(state, ONE, "place two")).reason):toBe("artifact_binding_conflict")
			local second = input(state, TWO, "place two")
			state.files["live.rbxl"] = "swapped"
			expect(Prepared.run(policy, host, second).reason):toBe("prepared_bytes_changed")
			second.identityBytes = "commit " .. ONE
			expect(Prepared.run(policy, host, second).reason):toBe("source_identity_invalid")
			expect(Prepared.run(policy, host, input(state, TWO, "place two")).published):toBe(true)
			expect(state.publishes):toBe(2)
		end)

		it("retries a refusal that never reached the upload", function()
			local state, host = fixture()
			local first = input(state, ONE, "place one")
			state.online = false
			expect(Prepared.run(policy, host, first).reason):toBe("readback_unavailable")
			state.online, state.failure = true, "preflight_refused"
			expect(Prepared.run(policy, host, first).reason):toBe("operator_preflight_failed")
			state.failure = nil
			expect(Prepared.run(policy, host, first).published):toBe(true)
		end)

		it("holds an ambiguous upload until a readback proves it did not land", function()
			local state, host = fixture()
			local first = input(state, ONE, "place one")
			state.failure = "connection lost"
			local lost = Prepared.run(policy, host, first)
			expect(lost.reason):toBe("publish_ambiguous")
			expect(lost.reconcile):toBe(true)
			state.failure = nil
			expect(Prepared.run(policy, host, first).reason):toBe("retry_refused")
			expect(state.publishes):toBe(1)
			state.updateTime = "2025-12-31T23:59:59Z"
			expect(Prepared.reconcile(policy, host).reason):toBe("reconciled_unpublished")
			expect(Prepared.run(policy, host, first).published):toBe(true)
			expect(Prepared.run(policy, host, first).published):toBe(true)
			expect(state.publishes):toBe(2)
		end)

		it("reconciles a second ambiguous attempt without overwriting the first", function()
			local state, host = fixture()
			local first = input(state, ONE, "place one")
			state.failure = "connection lost"
			state.updateTime = "2025-12-31T23:59:59Z"
			for _ = 1, 3 do
				expect(Prepared.run(policy, host, first).reason):toBe("publish_ambiguous")
				expect(Prepared.reconcile(policy, host).reason):toBe("reconciled_unpublished")
			end
			state.failure = nil
			expect(Prepared.run(policy, host, first).published):toBe(true)
			expect(state.publishes):toBe(4)
		end)

		it("never republishes over an upload that landed with an unknown version", function()
			local state, host = fixture()
			state.failure = "connection lost"
			Prepared.run(policy, host, input(state, ONE, "place one"))
			state.failure, state.updateTime = nil, "2026-01-01T00:00:05Z"
			expect(Prepared.reconcile(policy, host).reason):toBe("reconciled_published_unknown_version")
			expect(Prepared.run(policy, host, input(state, TWO, "place two")).reason):toBe("published_unknown_version")
			expect(Prepared.reconcile(policy, host).reason):toBe("reconciliation_not_held")
			expect(state.publishes):toBe(1)
		end)

		it("refuses a receipt that its immutable attempt does not support", function()
			local state, host = fixture()
			local first = input(state, ONE, "place one")
			Prepared.run(policy, host, first)
			local receipt = assert(json.asObject(json.deserialize(state.files[CANONICAL])))
			receipt.reason = "edited"
			state.files[CANONICAL] = json.serialize(receipt)
			local edited = Prepared.check(policy, host, first)
			expect(edited.detail):toBe(CANONICAL .. ":immutable_binding")
			state.files[CANONICAL] = "{}"
			expect(Prepared.check(policy, host, first).reason):toBe("receipt_invalid")
			state.files[CANONICAL] = nil
			expect(Prepared.check(policy, host, first).reason):toBe("retry_refused")
		end)

		it("retries only a refused preflight", function()
			local calls, waited = 0, 0
			local problems: { string } = { "preflight_refused", "preflight_refused" }
			local publish = Prepared.retrying(
				function(): (string, unknown, unknown)
					calls += 1
					local problem: string? = problems[calls]
					if problem then
						error(problem, 0)
					end
					return "9", nil, nil
				end,
				policy.preflightRefusal,
				function(seconds)
					waited += seconds
				end,
				{ 1, 2 }
			)
			expect((publish("", "", "", ""))):toBe("9")
			expect(waited):toBe(3)
			calls, problems = 0, { "connection lost" }
			expect((pcall(publish, "", "", "", ""))):toBe(false)
			expect(calls):toBe(1)
		end)
	end)
end
