--!strict
local fs = require("@std/fs")
local Bdd = require("@verify/src/bdd")
local Verify = require("@verify/src/core")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Markers = require("./lib/lane-markers")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	test.describe("lane markers", function()
		test.it("moves a claimed marker to the landing directory and back without overwriting", function()
			Temporary.run(Temporary.root(), "lane-markers", function(dir)
				local directories = { claimed = dir .. "/claimed", landing = dir .. "/landing" }
				fs.createDirectory(directories.claimed)
				fs.writeStringToFile(directories.claimed .. "/job.txt", "brief\n")
				test.expect(Markers.queued(directories, "job")):toBe(true)
				test.expect(fs.exists(directories.claimed .. "/job.txt")):toBe(false)
				test.expect(fs.readFileToString(directories.landing .. "/job.txt")):toBe("brief\n")
				test.expect(Markers.queued(directories, "job")):toBe(false)
				test.expect(Markers.queued(directories, "unclaimed")):toBe(false)
				fs.writeStringToFile(directories.claimed .. "/job.txt", "newer\n")
				test.expect(Markers.returned(directories, "job")):toBe(false)
				test.expect(fs.readFileToString(directories.claimed .. "/job.txt")):toBe("newer\n")
				fs.remove(directories.claimed .. "/job.txt")
				test.expect(Markers.returned(directories, "job")):toBe(true)
				test.expect(fs.readFileToString(directories.claimed .. "/job.txt")):toBe("brief\n")
				test.expect(fs.exists(directories.landing .. "/job.txt")):toBe(false)
				test.expect(pcall(Markers.move, directories.claimed, directories.landing, "../job")):toBe(false)
				return true
			end)
		end)
	end)
end
