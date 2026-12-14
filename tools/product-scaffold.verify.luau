--!strict

local Bdd = require("@verify/src/bdd")
local Scaffold = require("./lib/product-scaffold")
local Temporary = require("@verify/src/checks").temporaryDirectory
local Verify = require("@verify/src/core")
local fs = require("@std/fs")
local process = require("@std/process")

return function(suite: Verify.Harness)
	local test = Bdd.create(suite)
	local expect = test.expect
	test.it("pins the package, alias and shared guides while linking local documents", function()
		local files: { [string]: string } = {}
		for _, file in Scaffold.plan("v9.9.9", fs.readFileToString) do
			expect(files[file.path]):toBe(nil)
			files[file.path] = file.text
		end
		for _, name in { "STATE", "STRATEGY", "OPERATOR", "FEATURES", "OWNER", "BACKLOG", "ACCEPTANCE" } do
			expect(files[name .. ".md"] ~= nil):toBe(true)
		end
		expect(files["AGENTS.md"]:find("lute run tools/seat.luau", 1, true) ~= nil):toBe(true)
		expect(files["STATE.md"]:find("](STRATEGY.md)", 1, true) ~= nil):toBe(true)
		expect(files["OPERATOR.md"]:find("/blob/v9.9.9/docs/api.md#operator-brief", 1, true) ~= nil):toBe(true)
		expect(files["pkg.luau"]:find('rev = "v9.9.9"', 1, true) ~= nil):toBe(true)
		expect(files[".config.luau"]:find("./.lpm/execute@v9.9.9", 1, true) ~= nil):toBe(true)
		expect(files["rokit.toml"]:find(fs.readFileToString("rokit.toml"), 1, true)):toBe(1)
		expect(files["rokit.toml"]:find("rojo-rbx/rojo@", 1, true) ~= nil):toBe(true)
		expect(files[".github/pull_request_template.md"]):toBe(fs.readFileToString(".github/pull_request_template.md"))
		expect(pcall(Scaffold.plan, "main", fs.readFileToString)):toBe(false)
	end)

	test.it("runs the packaged scaffold, burn-down, seat and report reader in a fresh checkout", function()
		Temporary.run(Temporary.root(), "product", function(repo)
			local packageRoot = ".lpm/execute@v9.9.9"
			local lute = tostring(process.execPath())
			local listed = process.run({ lute, "pkg", "publish", "--list" })
			assert(listed.ok, listed.stderr)
			for path in listed.stdout:gmatch("[^\r\n]+") do
				if path ~= "PUBLISHED_README.md" then
					local full = repo .. "/" .. packageRoot .. "/" .. path
					fs.createDirectory(assert(full:match("^(.*)/")), { makeParents = true })
					fs.copy(path, full)
				end
			end
			local function run(...: string): string
				local result = process.run({ ... }, { cwd = repo })
				assert(result.ok, result.stdout .. result.stderr)
				return result.stdout
			end
			local tool = packageRoot .. "/tools/scaffold-product.luau"
			run(lute, "run", tool, ".")
			fs.writeStringToFile(repo .. "/BACKLOG.md", "keep")
			expect(run(lute, "run", tool, "."):find("kept BACKLOG.md", 1, true) ~= nil):toBe(true)
			expect(fs.readFileToString(repo .. "/BACKLOG.md")):toBe("keep")
			run("git", "init", "-b", "main")
			run(
				"git",
				"-c",
				"user.name=voidmeld",
				"-c",
				"user.email=158495725+voidmeld@users.noreply.github.com",
				"commit",
				"--allow-empty",
				"-m",
				"fixture"
			)
			run("git", "update-ref", "refs/remotes/origin/main", "HEAD")
			run(lute, "run", packageRoot .. "/tools/check-links.luau")
			local summary = run(lute, "run", "tools/burndown.luau")
			expect(summary:find("unmeasured 1", 1, true) ~= nil):toBe(true)
			expect(run(lute, "run", packageRoot .. "/tools/checklist-burndown.luau", "--check", "ACCEPTANCE.md")):toBe(
				summary
			)
			local function seat(): string
				return run(lute, "run", "tools/seat.luau")
			end
			expect(seat():match("^Next\n  (.-) %->")):toBe("P-01 unmeasured")
			fs.writeStringToFile(repo .. "/inbox", "check the motion clips")
			local message = process.run({ lute, "run", "tools/seat.luau" }, {
				cwd = repo,
				env = { PRODUCT_SUPERVISOR_INBOX = "inbox" },
			})
			expect(message.stdout:match("^Next\n  (.-) %->")):toBe("message: check the motion clips")
			expect(fs.readFileToString(repo .. "/inbox")):toBe("check the motion clips")
			run(lute, "run", "tools/lanes.luau", "status")
			local state = repo .. "/.ops/lanes/"
			for _, name in { "reports", "land-queue", "doing" } do
				fs.createDirectory(state .. name, { makeParents = true })
			end
			fs.writeStringToFile(state .. "reports/alpha.txt", "ready")
			fs.writeStringToFile(state .. "land-queue/1-beta.running", "")
			fs.writeStringToFile(state .. "doing/gamma.txt", "brief")
			expect(seat():match("^Next\n  (.-) %->")):toBe("unread report: alpha")
			expect(run(lute, "run", "tools/lanes.luau", "read", "alpha")):toBe("ready\n")
			expect(seat():match("^Next\n  (.-) %->")):toBe("beta: its landing process is gone")
			fs.remove(state .. "land-queue/1-beta.running")
			expect(seat():match("^Next\n  (.-) %->")):toBe("gamma: no worktree")
			fs.writeStringToFile(repo .. "/ACCEPTANCE.md", "")
			expect(process.run({ lute, "run", "tools/burndown.luau" }, { cwd = repo }).ok):toBe(false)
			return true
		end)
	end)
end
