--!strict

return {
	lute = {
		lint = {
			ignores = { "build/**", ".lute/**", ".lpm/**", "vendor/**" },
			globals = {},
			rulepaths = {
				"tools/module-boundary.luau",
				"tools/specification-policy.luau",
				".lpm/verify@1685fa877bc483f8f9a4164d41cfa94682abd15f/src/checks/lint-rules/global_table_usage.luau",
				".lpm/verify@1685fa877bc483f8f9a4164d41cfa94682abd15f/src/checks/lint-rules/type_check_inside_call.luau",
				".lpm/verify@1685fa877bc483f8f9a4164d41cfa94682abd15f/src/checks/lint-rules/bad_string_escape.luau",
				".lpm/verify@1685fa877bc483f8f9a4164d41cfa94682abd15f/src/checks/lint-rules/type_boundaries.luau",
				".lpm/verify@1685fa877bc483f8f9a4164d41cfa94682abd15f/src/checks/lint-rules/source_directives.luau",
			},
			ruleconfigs = {
				source_directives = { ignores = { "pkg.lock.luau" } },
			},
		},
	},
}
