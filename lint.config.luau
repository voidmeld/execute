--!strict

return {
	lute = {
		lint = {
			ignores = { "build/**", ".lute/**", ".lpm/**", "vendor/**" },
			globals = {},
			rulepaths = {
				"tools/module-boundary.luau",
				"tools/specification-policy.luau",
				".lpm/verify@f1d5f7686ba1d5fd6616d3e6338ceb0291526275/src/checks/lint-rules/global_table_usage.luau",
				".lpm/verify@f1d5f7686ba1d5fd6616d3e6338ceb0291526275/src/checks/lint-rules/type_check_inside_call.luau",
				".lpm/verify@f1d5f7686ba1d5fd6616d3e6338ceb0291526275/src/checks/lint-rules/bad_string_escape.luau",
				".lpm/verify@f1d5f7686ba1d5fd6616d3e6338ceb0291526275/src/checks/lint-rules/type_boundaries.luau",
				".lpm/verify@f1d5f7686ba1d5fd6616d3e6338ceb0291526275/src/checks/lint-rules/source_directives.luau",
			},
			ruleconfigs = {
				source_directives = { ignores = { "pkg.lock.luau" } },
			},
		},
	},
}
