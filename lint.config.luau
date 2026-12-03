--!strict

return {
	lute = {
		lint = {
			ignores = { "build/**", ".lute/**", ".lpm/**", "vendor/**" },
			globals = {},
			rulepaths = {
				"tools/module-boundary.luau",
				".lpm/verify@50ee18e32cd72d5d980f8c715d09d39f225ad987/src/checks/lint-rules/global_table_usage.luau",
				".lpm/verify@50ee18e32cd72d5d980f8c715d09d39f225ad987/src/checks/lint-rules/type_check_inside_call.luau",
				".lpm/verify@50ee18e32cd72d5d980f8c715d09d39f225ad987/src/checks/lint-rules/bad_string_escape.luau",
				".lpm/verify@50ee18e32cd72d5d980f8c715d09d39f225ad987/src/checks/lint-rules/type_boundaries.luau",
				".lpm/verify@50ee18e32cd72d5d980f8c715d09d39f225ad987/src/checks/lint-rules/source_directives.luau",
			},
			ruleconfigs = {
				source_directives = { ignores = { "pkg.lock.luau" } },
			},
		},
	},
}
