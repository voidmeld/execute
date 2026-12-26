--!strict
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local json = require("@std/json")
local StatusFeed = require("./lib/status-feed")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect

	test.describe("status snapshots and event webhooks", function()
		test.it("formats honest text and JSON snapshots with acceptance, host pressure, stalls and blockers", function()
			local snapshot: StatusFeed.Snapshot = {
				timestamp = 7200,
				acceptance = { total = 416, pass = 28, sourcePass = 61, partial = 119, fail = 55, unmeasured = 96 },
				landing = { revision = "abc1234", ageSeconds = 900, waiting = 4 },
				pressure = {
					sample = { average = 12.5, cores = 12 },
					swap = { totalMiB = 20480, usedMiB = 10240, freeMiB = 10240, ratio = 0.5 },
				},
				activeWorkers = 3,
				stalled = {
					{ id = "worker-a", pid = 42, reason = "no-progress", stalledSeconds = 2400 },
				},
				blockers = {
					{ id = "host-stall", summary = "slow launches", since = 0, ownerAction = "reboot" },
				},
				waitingOnOwner = { "Confirm release scope" },
				note = "batch 6 in preflight",
			}
			local text = StatusFeed.formatText(snapshot)
			expect(string.find(text, "Acceptance: 28/416 pass", 1, true) ~= nil):toBe(true)
			expect(string.find(text, "Main: abc1234 (15m ago, 4 waiting)", 1, true) ~= nil):toBe(true)
			expect(string.find(text, "Host: load 12.50 on 12 cores; swap 50%", 1, true) ~= nil):toBe(true)
			expect(string.find(text, "Workers: 3 active", 1, true) ~= nil):toBe(true)
			expect(string.find(text, "Stalled: 1 - worker-a (no-progress 40m)", 1, true) ~= nil):toBe(true)
			expect(string.find(text, "Blockers: 1 - host-stall (2.0h: slow launches)", 1, true) ~= nil):toBe(true)
			expect(string.find(text, "Waiting on owner: 1 - Confirm release scope", 1, true) ~= nil):toBe(true)
			expect(string.find(text, "Note: batch 6 in preflight", 1, true) ~= nil):toBe(true)

			local decoded = json.asObject(json.deserialize(StatusFeed.formatJson(snapshot)))
			expect(decoded ~= nil):toBe(true)
			if decoded then
				expect(decoded.timestamp):toBe(7200)
				expect(decoded.activeWorkers):toBe(3)
				local acc = json.asObject(decoded.acceptance)
				expect(acc ~= nil and acc.pass == 28 and acc.total == 416):toBe(true)
			end

			local idle = StatusFeed.formatText({ timestamp = 100 })
			expect(string.find(idle, "Stalled: none", 1, true) ~= nil):toBe(true)
			expect(string.find(idle, "Blockers: none", 1, true) ~= nil):toBe(true)
			expect(string.find(idle, "Waiting on owner: none", 1, true) ~= nil):toBe(true)
		end)

		test.it("builds JSON and webhook payloads and reports partial delivery failures without throwing", function()
			local event: StatusFeed.Event = {
				kind = "ship",
				title = "Wave 5 live",
				summary = "All five places passed live entry.",
				revision = "def5678",
				artifacts = { "captures/desktop.jpg", "captures/clip.mp4" },
				fields = { Pass = "35/416", Release = "v1.4" },
			}
			local rawJson = json.asObject(json.deserialize(StatusFeed.payload(event)))
			expect(rawJson ~= nil and rawJson.kind == "ship" and rawJson.revision == "def5678"):toBe(true)

			local webhook = json.asObject(json.deserialize(StatusFeed.payload(event, "webhook")))
			expect(webhook ~= nil and webhook.content == "[ship] Wave 5 live"):toBe(true)
			expect(pcall(StatusFeed.payload, event, "xml")):toBe(false)

			local seen: { string } = {}
			local delivery = StatusFeed.publish(
				event,
				{ "https://ok.example/hook", "https://bad.example/hook", "https://throw.example/hook" },
				function(url, body)
					table.insert(seen, url .. "#" .. tostring(#body > 0))
					if url == "https://ok.example/hook" then
						return true, nil
					elseif url == "https://bad.example/hook" then
						return false, "HTTP 503"
					end
					error("socket closed", 0)
				end,
				"webhook"
			)
			expect(delivery.sent):toBe(1)
			expect(#delivery.failed):toBe(2)
			expect(string.find(delivery.failed[1], "HTTP 503", 1, true) ~= nil):toBe(true)
			expect(string.find(delivery.failed[2], "socket closed", 1, true) ~= nil):toBe(true)
			expect(#seen):toBe(3)
		end)
	end)
end
