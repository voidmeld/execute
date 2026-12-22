--!strict

export type Pin =
	{ read source: string, read rev: string, read commit: string, read dev: boolean, read follows: string? }

local pins: { read [string]: Pin } = {
	compose = {
		source = "https://github.com/voidmeld/compose",
		rev = "v0.9.2",
		commit = "1c81978d288ffecbb4ca1bbfaef31abffc3c0067",
		dev = false,
		follows = "facet",
	},
	facet = {
		source = "https://github.com/josha/Facet",
		rev = "v0.23.2",
		commit = "cd616e8776d533cb2b678cdfbe283694e925ceb7",
		dev = false,
	},
	generate = {
		source = "https://github.com/voidmeld/generate",
		rev = "v0.17.0",
		commit = "476846e9fe5c6aafb640fe466eaa8335abe48083",
		dev = true,
	},
	play = {
		source = "https://github.com/voidmeld/play",
		rev = "v0.42.3",
		commit = "449d088fc127d322841a9e5dbced8dedd209e968",
		dev = false,
	},
	verify = {
		source = "https://github.com/voidmeld/verify",
		rev = "v0.21.1",
		commit = "e44ca89910bc03d59805d161654a412d5c555882",
		dev = true,
	},
}

return table.freeze(pins)
