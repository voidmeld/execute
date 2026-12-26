--!strict
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local JudgeGate = require("./lib/judge-gate")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect

	test.describe("pre-judge capture gate", function()
		test.it("accepts a complete packet that matches revision, sizes, budgets and extra checks", function()
			local files: { [string]: boolean } = {
				["/tmp/desktop.jpg"] = true,
				["/tmp/phone.jpg"] = true,
				["/tmp/phone.mp4"] = true,
			}
			local packet = JudgeGate.packet("abc1234", {
				{
					view = "desktop",
					path = "/tmp/desktop.jpg",
					kind = "still",
					width = 1280,
					height = 720,
					meanLuma = 0.42,
					maxLuma = 0.58,
					hudOverlapPx = 0,
				},
				{
					view = "phone_portrait",
					path = "/tmp/phone.jpg",
					kind = "frame",
					width = 390,
					height = 844,
					meanLuma = 0.35,
					maxLuma = 0.55,
					hudOverlapPx = 0,
				},
				{
					view = "phone_portrait",
					path = "/tmp/phone.mp4",
					kind = "clip",
					width = 390,
					height = 844,
					fps = 30,
					terminalSnap = false,
				},
			}, { zeroConsoleErrors = true })
			local result = JudgeGate.validate(packet, {
				expectedRevision = "abc1234",
				requiredViews = { "desktop", "phone_portrait" },
				requiredClips = { "phone_portrait" },
				viewSizes = {
					desktop = { width = 1280, height = 720 },
					phone_portrait = { width = 390, height = 844 },
				},
				budget = {
					maxLuma = 0.6,
					minLuma = 0.1,
					maxHudOverlapPx = 0,
					minFps = 28,
					rejectTerminalSnap = true,
				},
				requiredChecks = { "zeroConsoleErrors" },
			}, function(path)
				return files[path] == true
			end)
			expect(result.ready):toBe(true)
			expect(result.findings):toEqual({})
			expect(JudgeGate.format(result)):toBe("judge-gate: ready")
		end)

		test.it("flags revision drift, missing files, viewport mismatch, budgets, clips and extra checks", function()
			local files: { [string]: boolean } = {
				["/tmp/phone.jpg"] = true,
				["/tmp/phone.mp4"] = true,
				["/tmp/bad.bin"] = true,
			}
			local packet = JudgeGate.packet("old999", {
				{
					view = "phone_portrait",
					path = "/tmp/phone.jpg",
					kind = "still",
					width = 390,
					height = 864,
					meanLuma = 0.04,
					maxLuma = 0.62,
					hudOverlapPx = 14.5,
				},
				{
					view = "phone_portrait",
					path = "/tmp/phone.mp4",
					kind = "clip",
					width = 390,
					height = 844,
					fps = 15,
					terminalSnap = true,
				},
				{
					view = "desktop",
					path = "/tmp/missing.jpg",
					kind = "still",
					width = 1280,
					height = 720,
				},
				{
					view = "desktop",
					path = "/tmp/bad.bin",
					kind = "raw",
					width = 1280,
					height = 720,
				},
			}, { zeroConsoleErrors = false })
			local result = JudgeGate.validate(packet, {
				expectedRevision = "new111",
				requiredViews = { "desktop", "phone_portrait" },
				requiredClips = { "desktop", "phone_portrait" },
				viewSizes = {
					desktop = { width = 1280, height = 720 },
					phone_portrait = { width = 390, height = 844 },
				},
				budget = {
					maxLuma = 0.6,
					minLuma = 0.08,
					maxHudOverlapPx = 0,
					minFps = 28,
					rejectTerminalSnap = true,
				},
				requiredChecks = { "zeroConsoleErrors", "assetIdsMounted" },
			}, function(path)
				return files[path] == true
			end)
			expect(result.ready):toBe(false)
			local codes: { [string]: boolean } = {}
			for _, finding in result.findings do
				codes[finding.code] = true
			end
			for _, code in
				{
					"revision-mismatch",
					"missing-file",
					"missing-view",
					"missing-clip",
					"invalid-kind",
					"viewport-size",
					"luma-high",
					"luma-low",
					"hud-overlap",
					"low-fps",
					"terminal-snap",
					"failed-check",
				}
			do
				expect(codes[code]):toBe(true)
			end
			local formatted = JudgeGate.format(result)
			expect(string.find(formatted, "judge-gate: blocked", 1, true) ~= nil):toBe(true)
			expect(string.find(formatted, "[viewport-size] phone_portrait:", 1, true) ~= nil):toBe(true)
		end)
	end)
end
