--!strict
local fs = require("@std/fs")
local spec = require("./spec")
local Markers = require("./lib/lane-markers")

return spec(function(_, expect, describe, inDirectory)
	describe("lane markers", function()
		inDirectory(
			"moves a claimed marker to the landing directory and back without overwriting",
			"lane-markers",
			function(dir)
				local directories = { claimed = dir .. "/claimed", landing = dir .. "/landing" }
				fs.createDirectory(directories.claimed)
				fs.writeStringToFile(directories.claimed .. "/job.txt", "brief\n")
				expect(Markers.queued(directories, "job")):toBe(true)
				expect(fs.exists(directories.claimed .. "/job.txt")):toBe(false)
				expect(fs.readFileToString(directories.landing .. "/job.txt")):toBe("brief\n")
				expect(Markers.queued(directories, "job")):toBe(false)
				expect(Markers.queued(directories, "unclaimed")):toBe(false)
				fs.writeStringToFile(directories.claimed .. "/job.txt", "newer\n")
				expect(Markers.returned(directories, "job")):toBe(false)
				expect(fs.readFileToString(directories.claimed .. "/job.txt")):toBe("newer\n")
				fs.remove(directories.claimed .. "/job.txt")
				expect(Markers.returned(directories, "job")):toBe(true)
				expect(fs.readFileToString(directories.claimed .. "/job.txt")):toBe("brief\n")
				expect(fs.exists(directories.landing .. "/job.txt")):toBe(false)
				expect(pcall(Markers.move, directories.claimed, directories.landing, "../job")):toBe(false)
			end
		)
	end)
end)
