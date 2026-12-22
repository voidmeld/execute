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
		rev = "v0.23.5",
		commit = "d65ee80ee6eb18459e951820be2e91cf8e07058c",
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
		rev = "v0.42.5",
		commit = "3ba845aa481f880def079f37c97fc8e2eec71f9f",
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
