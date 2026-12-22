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
		rev = "v0.23.0",
		commit = "8d6f87d8530f5525272996e3c80bdcf40a170de7",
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
		rev = "v0.42.2",
		commit = "4fb8e5efbdd90e53b4fc0326e72e87a00b02e363",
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
