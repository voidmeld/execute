--!strict
local fs = require("@std/fs")
local process = require("@lute/process")
local WorkerSetup = require("./worker-setup")
local ended = require("../../tools/test-extensions").ended
local spec = require("../../tools/spec")
local function sh(cwd: string, command: { string }): string
	local result = process.run(command, { cwd = cwd })
	assert(result.ok, table.concat(command, " ") .. ": " .. result.stderr)
	return (string.gsub(result.stdout, "%s+$", ""))
end
local function write(path: string, contents: string)
	fs.writeStringToFile(path, contents)
end
local function commit(repo: string, message: string)
	sh(repo, { "git", "add", "-A" })
	sh(repo, { "git", "-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-q", "-m", message })
end
local function initRepository(root: string): string
	local primary = root .. "/primary"
	sh(root, { "git", "init", "-q", "-b", "main", primary })
	write(primary .. "/.gitignore", "*.project.json\n!tracked.project.json\nbuild/\n")
	write(primary .. "/source.txt", "one\n")
	write(primary .. "/tracked.project.json", "{}\n")
	write(primary .. "/deps.lock", "lock1\n")
	commit(primary, "base")
	return primary
end
type Recorder = {
	calls: { string },
	scripted: { [string]: WorkerSetup.CommandResult | (() -> WorkerSetup.CommandResult) },
}
local function checkoutHost(root: string, recorder: Recorder): WorkerSetup.Host
	local function resolve(path: string): string
		return if string.sub(path, 1, 1) == "/" or string.match(path, "^%a:/") then path else root .. "/" .. path
	end
	return {
		run = function(command: { string }, cwd: string?): WorkerSetup.CommandResult
			local joined = table.concat(command, " ")
			table.insert(recorder.calls, joined)
			local scripted = recorder.scripted[joined]
			if scripted ~= nil then
				return if type(scripted) == "function" then scripted() else scripted
			end
			if command[1] ~= "git" then
				return ended(127, "", "unscripted " .. joined)
			end
			local result = process.run(command, { cwd = if cwd ~= nil then cwd else root })
			return ended(result.exitcode, result.stdout, result.stderr)
		end,
		exists = function(path: string): boolean
			return fs.exists(resolve(path))
		end,
		modified = function(path: string): number?
			local ok, metadata = pcall(fs.metadata, resolve(path))
			return if ok then metadata.modified:toSeconds() else nil
		end,
		read = function(path: string): string?
			return if fs.exists(resolve(path)) then fs.readFileToString(resolve(path)) else nil
		end,
		write = function(path: string, contents: string)
			write(resolve(path), contents)
		end,
		remove = function(path: string)
			fs.remove(resolve(path))
		end,
		createDirectory = function(path: string)
			fs.createDirectory(resolve(path), { makeParents = true })
		end,
	}
end
local function recorder(): Recorder
	return { calls = {}, scripted = {} }
end
local function count(calls: { string }, text: string): number
	local total = 0
	for _, call in calls do
		if string.find(call, text, 1, true) ~= nil then
			total += 1
		end
	end
	return total
end
local function age(path: string)
	sh(".", { "touch", "-t", "200001010000", path })
end
return spec(function(_, expect, describe, inDirectory)
	local function case(name: string, body: (WorkerSetup.Host, Recorder, string, string) -> ())
		inDirectory(name, "execute-worktree", function(directory)
			local primary = initRepository(directory)
			local rec = recorder()
			body(checkoutHost(primary, rec), rec, primary, directory)
		end)
	end
	describe("worktree", function()
		case("creates, reuses and refuses worktrees and reports a moved base", function(host, _, primary, directory)
			local path = directory .. "/helper"
			local function ensure(at: string, branch: string): WorkerSetup.StepOutcome
				return WorkerSetup.ensureWorktree({ repo = primary, path = at, branch = branch, base = "main" }, host)
			end
			local created = ensure(path, "helper/a")
			assert(created.status == "PASS")
			expect(created.detail):toContain("new branch helper/a from main")
			expect(sh(path, { "git", "rev-parse", "--abbrev-ref", "HEAD" })):toBe("helper/a")
			local reused = ensure(path, "helper/a")
			assert(reused.status == "SKIP")
			local wrong = ensure(path, "helper/b")
			assert(wrong.status == "FAIL")
			expect(wrong.detail):toContain("holds helper/a")
			sh(primary, { "git", "branch", "helper/c", "main" })
			local existing = ensure(directory .. "/c", "helper/c")
			assert(existing.status == "PASS")
			expect(existing.detail):toContain("existing branch")
			local occupied = ensure(directory .. "/d", "helper/c")
			assert(occupied.status == "FAIL")
			local config: WorkerSetup.Config = { base = "main", inputs = {} }
			expect(#WorkerSetup.freshness(config, checkoutHost(path, recorder()))):toBe(0)
			write(primary .. "/source.txt", "two\n")
			commit(primary, "move main")
			local findings = WorkerSetup.freshness(config, checkoutHost(path, recorder()))
			expect(#findings):toBe(1)
			expect(findings[1].kind):toBe("base_moved")
			expect(findings[1].detail):toContain("1 commit(s)")
			expect(findings[1].remedy):toContain("git rebase main")
			sh(path, { "git", "rebase", "main" })
			expect(#WorkerSetup.freshness(config, checkoutHost(path, recorder()))):toBe(0)
		end)
		case("syncs dependencies only when the lock changes", function(host, rec, primary)
			local config: WorkerSetup.Config = {
				base = "main",
				lock = { path = "deps.lock", marker = "build/.lock", sync = { "sync-tool" } },
				inputs = {},
			}
			rec.scripted["sync-tool"] = ended(0, "synced\n", "")
			local stale = WorkerSetup.freshness(config, host)
			expect(#stale):toBe(1)
			expect(stale[1].kind):toBe("lock_changed")
			expect(stale[1].remedy):toBe("sync-tool")
			local first = WorkerSetup.prepareCheckout(config, host, {})
			expect(first[1].status):toBe("PASS")
			expect(count(rec.calls, "sync-tool")):toBe(1)
			local second = WorkerSetup.prepareCheckout(config, host, {})
			expect(second[1].status):toBe("SKIP")
			expect(count(rec.calls, "sync-tool")):toBe(1)
			expect(#WorkerSetup.freshness(config, host)):toBe(0)
			write(primary .. "/deps.lock", "lock2\n")
			expect(WorkerSetup.freshness(config, host)[1].kind):toBe("lock_changed")
			WorkerSetup.prepareCheckout(config, host, {})
			expect(count(rec.calls, "sync-tool")):toBe(2)
			rec.scripted["sync-tool"] = ended(2, "", "no network\n")
			write(primary .. "/deps.lock", "lock3\n")
			local failed = WorkerSetup.prepareCheckout(config, host, {})
			expect(failed[1].status):toBe("FAIL")
			expect(failed[1].detail):toBe("exit 2: no network")
			expect(WorkerSetup.freshness(config, host)[1].kind):toBe("lock_changed")
		end)
		case("creates declared directories", function(host, _, primary)
			local config: WorkerSetup.Config =
				{ base = "main", directories = { "build", "build/generated" }, inputs = {} }
			local first = WorkerSetup.prepareCheckout(config, host, {})
			expect(first[1].status == "SKIP" or first[1].status == "PASS"):toBeTruthy()
			expect(fs.exists(primary .. "/build/generated")):toBeTruthy()
			expect(WorkerSetup.prepareCheckout(config, host, {})[2].status):toBe("SKIP")
		end)
		case(
			"runs appended steps after checkout preparation and continues after a failed step",
			function(host, _, primary)
				local config: WorkerSetup.Config = { base = "main", directories = { "build/generated" }, inputs = {} }
				local after: { WorkerSetup.Step } = {}
				local order: { string } = {}
				local statuses: { WorkerSetup.StepStatus } = { "PASS", "FAIL", "WARN" }
				for _, status in statuses do
					table.insert(after, {
						name = status,
						run = function(name: string): WorkerSetup.StepOutcome
							expect(fs.exists(primary .. "/build/generated")):toBeTruthy()
							table.insert(order, name)
							return { name = name, status = status, detail = "appended step" }
						end,
					})
				end
				local outcomes = WorkerSetup.prepareCheckout(config, host, after)
				expect(#outcomes):toBe(5)
				expect(outcomes[1].name):toBe("build/generated")
				expect(outcomes[2].name):toBe("stale generated manifests")
				expect(table.concat(order, ",")):toBe("PASS,FAIL,WARN")
				expect(WorkerSetup.failureCount(outcomes)):toBe(1)
			end
		)
		case("hydrates LFS pointer files", function(host, rec)
			local config: WorkerSetup.Config = { base = "main", lfs = true, inputs = {} }
			local hydrated = false
			rec.scripted["git lfs ls-files"] = function(): WorkerSetup.CommandResult
				return {
					exitcode = 0,
					stdout = if hydrated then "abc123 * art/a.rbxm\n" else "abc123 - art/a.rbxm\ndef456 * art/b.mp3\n",
					stderr = "",
				}
			end
			rec.scripted["git lfs pull"] = function(): WorkerSetup.CommandResult
				hydrated = true
				return ended(0, "", "")
			end
			local findings = WorkerSetup.freshness(config, host)
			expect(#findings):toBe(1)
			expect(findings[1].kind):toBe("lfs_pointer")
			expect(findings[1].subject):toBe("art/a.rbxm")
			local outcomes = WorkerSetup.prepareCheckout(config, host, {})
			expect(outcomes[1].status):toBe("PASS")
			expect(outcomes[1].detail):toBe("hydrated 1 LFS file(s)")
			expect(count(rec.calls, "git lfs pull")):toBe(1)
			local again = WorkerSetup.prepareCheckout(config, host, {})
			expect(again[1].status):toBe("SKIP")
			expect(count(rec.calls, "git lfs pull")):toBe(1)
			expect(#WorkerSetup.freshness(config, host)):toBe(0)
			rec.scripted["git lfs pull"] = ended(1, "", "smudge error\n")
			hydrated = false
			local failed = WorkerSetup.prepareCheckout(config, host, {})
			expect(failed[1].status):toBe("FAIL")
			expect(failed[1].detail):toContain("smudge error")
		end)
		case("removes undeclared generated manifests", function(host, _, primary)
			local config: WorkerSetup.Config = {
				base = "main",
				manifests = { pathspec = ":(glob)*.project.json", keep = { "declared.project.json" } },
				inputs = {},
			}
			write(primary .. "/declared.project.json", "{}\n")
			write(primary .. "/staging.project.json", "{}\n")
			write(primary .. "/other.txt", "kept\n")
			local findings = WorkerSetup.freshness(config, host)
			expect(#findings):toBe(1)
			expect(findings[1].kind):toBe("stale_manifest")
			expect(findings[1].subject):toBe("staging.project.json")
			local outcomes = WorkerSetup.prepareCheckout(config, host, {})
			expect(outcomes[1].status):toBe("PASS")
			expect(outcomes[1].detail):toBe("removed staging.project.json")
			expect(fs.exists(primary .. "/staging.project.json")):toBeFalsy()
			expect(fs.exists(primary .. "/declared.project.json")):toBeTruthy()
			expect(fs.exists(primary .. "/tracked.project.json")):toBeTruthy()
			expect(fs.exists(primary .. "/other.txt")):toBeTruthy()
			expect(WorkerSetup.prepareCheckout(config, host, {})[1].status):toBe("SKIP")
		end)
		case("ignores a collapsed ignored directory", function(host, rec)
			local config: WorkerSetup.Config = {
				base = "main",
				manifests = { pathspec = ":(glob)*.project.json", keep = {} },
				inputs = {},
			}
			rec.scripted["git ls-files --others --ignored --exclude-standard -- :(glob)*.project.json"] =
				ended(0, "cache/\n", "")
			expect(#WorkerSetup.freshness(config, host)):toBe(0)
			expect(WorkerSetup.prepareCheckout(config, host, {})[1].status):toBe("SKIP")
		end)
		case("regenerates and verifies generated inputs", function(host, rec, primary)
			local input: WorkerSetup.Input = {
				name = "generated",
				outputs = { "build/out.txt" },
				sources = { "source.txt" },
				regenerate = { "generate" },
			}
			local config: WorkerSetup.Config = { base = "main", inputs = { input } }
			rec.scripted["generate"] = function(): WorkerSetup.CommandResult
				fs.createDirectory(primary .. "/build", { makeParents = true })
				write(primary .. "/build/out.txt", "generated\n")
				return ended(0, "generated", "")
			end
			local missing = WorkerSetup.freshness(config, host)
			expect(#missing):toBe(1)
			expect(missing[1].kind):toBe("input_missing")
			expect(missing[1].remedy):toBe("generate")
			expect(WorkerSetup.prepareCheckout(config, host, {})[1].status):toBe("PASS")
			expect(WorkerSetup.prepareCheckout(config, host, {})[1].status):toBe("SKIP")
			expect(count(rec.calls, "generate")):toBe(1)
			expect(#WorkerSetup.freshness(config, host)):toBe(0)
			age(primary .. "/build/out.txt")
			local stale = WorkerSetup.freshness(config, host)
			expect(#stale):toBe(1)
			expect(stale[1].kind):toBe("input_stale")
			expect(stale[1].detail):toContain("older than source source.txt")
			expect((string.find(WorkerSetup.describeFinding(stale[1]), "STALE input_stale generated", 1, true))):toBe(1)
			expect(WorkerSetup.prepareCheckout(config, host, {})[1].status):toBe("PASS")
			expect(count(rec.calls, "generate")):toBe(2)
			rec.scripted["generate"] = ended(0, "", "")
			fs.remove(primary .. "/build/out.txt")
			local silent = WorkerSetup.prepareCheckout(config, host, {})
			expect(silent[1].status):toBe("FAIL")
			expect(silent[1].detail):toContain("absent")
		end)
	end)
end)
