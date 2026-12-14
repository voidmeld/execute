--!strict

return {
	lute = {
		lint = {
			ignores = { "pkg.lock.luau", ".lpm/**", ".lute/**" },
			globals = {},
			rulepaths = {
				".lpm/verify@<verify>/src/checks/lint-rules/global_table_usage.luau",
				".lpm/verify@<verify>/src/checks/lint-rules/type_check_inside_call.luau",
				".lpm/verify@<verify>/src/checks/lint-rules/bad_string_escape.luau",
				".lpm/verify@<verify>/src/checks/lint-rules/type_boundaries.luau",
				".lpm/verify@<verify>/src/checks/lint-rules/source_directives.luau",
			},
		},
	},
}
