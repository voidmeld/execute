--!strict

export type Pin =
	{ read source: string, read rev: string, read commit: string, read dev: boolean, read follows: string? }

local pins: { read [string]: Pin } = {
	compose = {
		source = "https://github.com/voidmeld/compose",
		rev = "v0.8.12",
		commit = "1621d12813d6f78ab6d1e483099d14a3523e513d",
		dev = false,
		follows = "facet",
	},
	facet = {
		source = "https://github.com/josha/Facet",
		rev = "v0.22.23",
		commit = "e3d2ea29a10c99e6c6a52a3df9d31dc93e7f7690",
		dev = false,
	},
	generate = {
		source = "https://github.com/voidmeld/generate",
		rev = "v0.16.0",
		commit = "4b2479b18e39b54b3dd0d3391a0054d85e913200",
		dev = true,
	},
	play = {
		source = "https://github.com/voidmeld/play",
		rev = "v0.41.2",
		commit = "b47f50406c735689dc88c9c97b14d756aca58eb0",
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
