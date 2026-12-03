--!strict

return {
	lute = {
		lint = {
			ignores = { "build/**", ".lute/**", ".lpm/**", "vendor/**" },
			globals = {},
			rulepaths = {
				"tools/module-boundary.luau",
				"tools/specification-policy.luau",
				".lpm/verify@c6adcda076021155793b3956fd9663e15941fe8e/src/checks/lint-rules/global_table_usage.luau",
				".lpm/verify@c6adcda076021155793b3956fd9663e15941fe8e/src/checks/lint-rules/type_check_inside_call.luau",
				".lpm/verify@c6adcda076021155793b3956fd9663e15941fe8e/src/checks/lint-rules/bad_string_escape.luau",
				".lpm/verify@c6adcda076021155793b3956fd9663e15941fe8e/src/checks/lint-rules/type_boundaries.luau",
				".lpm/verify@c6adcda076021155793b3956fd9663e15941fe8e/src/checks/lint-rules/source_directives.luau",
			},
			ruleconfigs = {
				source_directives = { ignores = { "pkg.lock.luau" } },
			},
		},
	},
}
