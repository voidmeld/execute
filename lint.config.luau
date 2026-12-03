--!strict

return {
	lute = {
		lint = {
			ignores = { "build/**", ".lute/**", ".lpm/**", "vendor/**" },
			globals = {},
			rulepaths = {
				"tools/module-boundary.luau",
				"tools/specification-policy.luau",
				".lpm/verify@07e48d9cdf46ec4d19eb34d5078dd63dba6c2031/src/checks/lint-rules/global_table_usage.luau",
				".lpm/verify@07e48d9cdf46ec4d19eb34d5078dd63dba6c2031/src/checks/lint-rules/type_check_inside_call.luau",
				".lpm/verify@07e48d9cdf46ec4d19eb34d5078dd63dba6c2031/src/checks/lint-rules/bad_string_escape.luau",
				".lpm/verify@07e48d9cdf46ec4d19eb34d5078dd63dba6c2031/src/checks/lint-rules/type_boundaries.luau",
				".lpm/verify@07e48d9cdf46ec4d19eb34d5078dd63dba6c2031/src/checks/lint-rules/source_directives.luau",
			},
			ruleconfigs = {
				source_directives = { ignores = { "pkg.lock.luau" } },
			},
		},
	},
}
