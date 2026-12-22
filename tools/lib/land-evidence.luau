--!strict

local Reports = require("./lane-reports")

local Evidence = {}

export type Waiver = "tooling-only" | "text-only"
export type Waivers = {
	allow: { Waiver }?,
	toolingExclude: { string }?,
	textLiterals: boolean?,
	refusedLanes: { string }?,
}
export type Policy = {
	reports: string,
	folder: string,
	branchPrefix: string,
	upstream: string,
	visible: { string },
	interface: { string },
	interfaceExclude: { string }?,
	motion: { string },
	exclude: { string },
	devices: { string },
	interfaceDevices: { string },
	motionDevices: { string }?,
	reviews: { string },
	motionWords: { string },
	dataFields: { string }?,
	dataFieldsExclude: { string }?,
	waivers: Waivers?,
	paths: ((string, { string }, string, string) -> { string })?,
}

export type Entry = { read name: string, read type: string }
export type Disk = {
	read exists: (string) -> boolean,
	read type: (string) -> string,
	read readFileToString: (string) -> string,
	read listDirectory: (string) -> { read [number]: Entry },
	read metadata: (string) -> { read size: number },
}

type Run = ({ string }, string) -> string

local function matches(path: string, patterns: { string }): boolean
	for _, pattern in patterns do
		if path:find(pattern) then
			return true
		end
	end
	return false
end

local function words(text: string): string
	return (text:gsub("(%l)(%u)", "%1 %2"):lower():gsub("[^%w]+", " "))
end

local function motion(text: string, prefixes: { string }): boolean
	local value = " " .. words(text)
	for _, prefix in prefixes do
		if value:find(" " .. prefix, 1, true) then
			return true
		end
	end
	return false
end

local function dataField(line: string): boolean
	local code = line:match("^%s*(.-)%s*$") or ""
	if code == "" or code:sub(1, 2) == "--" then
		return true
	end
	if not code:match("^[%l_][%w_]*%s*:%s*[%w_.]+%??,?$") and not code:match("^[%l_][%w_]*%s*=%s*[%a_][%w_.]*,?$") then
		return false
	end
	local visual =
		" text title label icon image color colour font style theme size width height padding layout position visible transparency children parent enabled alignment stroke background border gradient tint opacity radius scale spacing anchor order rotation "
	for word in words(code):gmatch("%a+") do
		if visual:find(" " .. word .. " ", 1, true) then
			return false
		end
	end
	return true
end

local function inspect(diff: string, prefixes: { string }): (boolean, boolean)
	local hunk, changed, fields, moving = false, false, true, false
	for line in diff:gmatch("[^\n]+") do
		if line:match("^diff %-%-git ") then
			hunk = false
		elseif line:match("^@@ ") then
			hunk = true
		elseif hunk and line:match("^[+-]") then
			changed = true
			local value = line:sub(2)
			fields = fields and dataField(value)
			moving = moving or motion(value, prefixes)
		end
	end
	return changed and fields, moving
end

local function field(block: { string }, key: string): string?
	local prefix = key .. ":"
	local result: string? = nil
	for _, line in block do
		if line:sub(1, #prefix) == prefix then
			if result then
				return nil
			end
			result = line:sub(#prefix + 1):match("^%s*(.-)%s*$")
		end
	end
	return result
end

local function claimed(block: { string }): Waiver?
	local frames = field(block, "Frames") or ""
	local reason = frames:match("^none%s*%((.-)%)$") or frames
	if reason:match("^tooling[- ]only:%s*%S") then
		return "tooling-only"
	end
	local text = reason:match("^text[- ]only:%s*(.*)$")
	local quote = if text then text:match('"([^"]+)"') or text:match("“(.-)”") or "" else ""
	return if quote:find("%S") then "text-only" else nil
end

local function interpolated(line: string, at: number): (string?, number)
	local kept = "`"
	while at <= #line do
		local character = line:sub(at, at)
		if character == "\\" then
			at += 2
		elseif character == "`" then
			return kept .. "`", at + 1
		elseif character == "{" then
			local expression = line:match("^%b{}", at)
			if not expression then
				return nil, at
			end
			kept ..= expression
			at += #expression
		else
			at += 1
		end
	end
	return nil, at
end

local function shape(line: string, luau: boolean): string
	local kept = ""
	local at = 1
	while at <= #line do
		local character = line:sub(at, at)
		local literal: string? = nil
		local after = at
		if character == '"' or character == "'" then
			local close = at + 1
			while close <= #line and line:sub(close, close) ~= character do
				close += if line:sub(close, close) == "\\" then 2 else 1
			end
			if close > #line then
				return line
			end
			literal, after = line:sub(at + 1, close - 1), close + 1
		elseif character == "`" then
			local text, following = interpolated(line, at + 1)
			if not text then
				return line
			end
			kept ..= text
			at = following
			continue
		elseif luau and line:match("^%-%-", at) then
			if line:match("^%-%-%[=*%[", at) then
				return line
			end
			break
		elseif luau and line:match("^%[=*%[", at) then
			local equals = line:match("^%[(=*)%[", at) or ""
			local first = at + #equals + 2
			local close, last = line:find("]" .. equals .. "]", first, true)
			if not close or not last then
				return line
			end
			literal, after = line:sub(first, close - 1), last + 1
		end
		if literal then
			local code = kept:match("%f[%w_]require%s*%(?%s*$") or literal:match("^%a[%w+.-]*://")
			kept ..= if code then '"' .. literal .. '"' else '""'
			at = after
		else
			kept ..= character
			at += 1
		end
	end
	return kept
end

local function literalsOnly(diff: string, path: string): boolean
	local luau = path:match("%.luau?$") ~= nil
	local hunk, compared, same = false, false, true
	local between = if luau then " " else "\0"
	local removed, added = "", ""
	local function code(text: string): string
		return (text:gsub("%s+", " "):gsub(" ?([^%w_]) ?", "%1"))
	end
	local function settle()
		same = same and code(removed) == code(added)
		removed, added = "", ""
	end
	for line in diff:gmatch("[^\n]+") do
		if line:match("^diff %-%-git ") then
			hunk = false
		elseif line:match("^@@ ") then
			settle()
			hunk = true
		elseif hunk and line:match("^[+-]") then
			compared = true
			local shaped = shape(line:sub(2), luau) .. between
			if line:sub(1, 1) == "+" then
				added ..= shaped
			else
				removed ..= shaped
			end
		end
	end
	settle()
	return compared and same
end

local function refusedLane(policy: Policy, lane: string?): boolean
	local lanes = if policy.waivers then policy.waivers.refusedLanes else nil
	return lanes ~= nil and matches(assert(lane, "name the lane to apply refusedLanes"), lanes)
end

local function waiverRefusal(
	policy: Policy,
	waiver: Waiver,
	lane: string?,
	selected: { string },
	changes: ({ string }) -> string
): string?
	local rule = policy.waivers
	if not rule then
		return nil
	elseif refusedLane(policy, lane) then
		return "lane " .. tostring(lane) .. " may not waive evidence"
	elseif rule.allow and not table.find(rule.allow, waiver) then
		return "this project accepts no " .. waiver .. " waiver"
	end
	for _, path in selected do
		if waiver == "tooling-only" and matches(path, rule.toolingExclude or {}) then
			return "a tooling-only waiver does not cover " .. path
		elseif waiver == "text-only" and rule.textLiterals and not literalsOnly(changes({ path }), path) then
			return "a text-only waiver does not cover " .. path .. ", which changes more than quoted text"
		end
	end
	return nil
end

local function frames(policy: Policy, interface: boolean, moving: boolean, files: { string }): ({ string }, boolean)
	local labels, required, found = {}, {}, {}
	local function add(group: { string }, needed: boolean)
		for _, label in group do
			assert(label:match("^[a-z0-9][a-z0-9_]*$"), "use lowercase device labels with underscores: " .. label)
			if not table.find(labels, label) then
				table.insert(labels, label)
			end
			if needed then
				required[label] = true
			end
		end
	end
	add(policy.devices, true)
	add(policy.interfaceDevices, interface)
	add(policy.motionDevices or {}, moving)
	local clip = false
	for _, file in files do
		local name = file:lower()
		if name:match("%.mp4$") or name:match("%.mov$") then
			clip = true
		elseif name:match("%.png$") or name:match("%.jpe?g$") then
			local device: string? = nil
			for _, label in labels do
				if name:find("%f[%w]" .. label:gsub("_", "[-_]") .. "%f[%W]") then
					if device then
						device = nil
						break
					end
					device = label
				end
			end
			if device then
				found[device] = true
			end
		end
	end
	local missing = {}
	for _, label in labels do
		if required[label] and not found[label] then
			table.insert(missing, label:gsub("_", " ") .. " frame")
		end
	end
	return missing, clip
end

function Evidence.problem(
	policy: Policy,
	report: string,
	paths: { string },
	changes: ({ string }) -> string,
	files: () -> { string },
	folder: string,
	lane: string?
): string?
	local block = Reports.summary(report)
	local interface: string? = nil
	local source: { string } = {}
	local selected: { string } = {}
	local moving, dataOnly = false, false
	for _, path in paths do
		if matches(path, policy.exclude) then
			continue
		end
		local ui = matches(path, policy.interface) and not matches(path, policy.interfaceExclude or {})
		local animation = matches(path, policy.motion)
		if not ui and not animation and not matches(path, policy.visible) then
			continue
		end
		table.insert(selected, path)
		moving = moving or animation or motion(path, policy.motionWords)
		if
			ui
			and not interface
			and matches(path, policy.dataFields or {})
			and not matches(path, policy.dataFieldsExclude or {})
		then
			local fields, motionChanged = inspect(changes({ path }), policy.motionWords)
			moving = moving or motionChanged
			if fields then
				dataOnly = true
				continue
			end
		else
			table.insert(source, path)
		end
		if ui then
			interface = interface or path
		end
	end
	if #selected == 0 then
		return nil
	end
	local waiver = if interface then nil else claimed(block)
	local refused: string? = nil
	if waiver and not (dataOnly and waiver == "text-only") then
		refused = waiverRefusal(policy, waiver, lane, selected, changes)
		if not refused then
			return nil
		end
	end
	if not moving and #source > 0 and #policy.motionWords > 0 then
		local _, motionChanged = inspect(changes(source), policy.motionWords)
		moving = motionChanged
	end
	local missing, clip = frames(policy, interface ~= nil, moving, files())
	local clips = field(block, "Clips") or ""
	if moving and not clip then
		local excused = clips:match("^none%s*%(no motion value changed:%s*%S.-%)$") ~= nil
		if excused and refusedLane(policy, lane) then
			refused = refused or "lane " .. tostring(lane) .. " may not waive evidence"
			excused = false
		end
		if not excused then
			table.insert(missing, "motion clip (.mp4 or .mov)")
		end
	end
	local gate = if interface then "interface change in " .. interface .. ": " else "visible evidence: "
	if #missing > 0 then
		return gate
			.. (if refused then refused .. "; " else "")
			.. "missing "
			.. table.concat(missing, " and ")
			.. " in "
			.. folder
			.. ". Add the evidence and retry."
	end
	if interface then
		for _, key in policy.reviews do
			if not (field(block, key) or ""):find("%S") then
				return gate .. "write one " .. key .. ": result in the report's first eight lines"
			end
		end
	end
	return nil
end

function Evidence.report(policy: Policy, run: Run, disk: Disk): (string, string) -> string?
	assert(#policy.devices > 0, "set at least one evidence device")
	return function(repo, lane)
		assert(lane:match("^[%w][%w_.%-]*$"), "invalid evidence lane")
		local path = repo .. "/" .. policy.reports .. "/" .. lane .. ".txt"
		local report = if disk.exists(path) then disk.readFileToString(path) else nil
		local problem = Reports.summaryProblem(report)
		if problem then
			error(path .. ": " .. problem, 0)
		end
		local function git(...: string): string
			return run({ "git", ... }, repo)
		end
		local branch = "refs/heads/" .. policy.branchPrefix .. lane .. "^{commit}"
		local tip = assert(git("rev-parse", "--verify", branch):match("^%x+"))
		local base = assert(git("merge-base", policy.upstream, tip):match("^%x+"))
		local paths = {}
		for name in git("diff", "--no-renames", "--name-only", "-z", base, tip):gmatch("[^%z]+") do
			table.insert(paths, name)
		end
		local selectPaths = policy.paths
		local folder = policy.folder .. "/" .. lane
		local function files(): { string }
			local full = repo .. "/" .. folder
			local names = {}
			local function walk(directory: string, prefix: string)
				for _, entry in disk.listDirectory(directory) do
					local path = directory .. "/" .. entry.name
					if entry.type == "dir" then
						walk(path, prefix .. entry.name .. "/")
					elseif entry.type == "file" and disk.metadata(path).size > 0 then
						table.insert(names, prefix .. entry.name)
					end
				end
			end
			if disk.exists(full) and disk.type(full) == "dir" then
				walk(full, "")
			end
			return names
		end
		local function changes(selected: { string }): string
			return git(
				"--literal-pathspecs",
				"diff",
				"--no-ext-diff",
				"--no-textconv",
				"--no-color",
				"--no-renames",
				"-U0",
				base,
				tip,
				"--",
				table.unpack(selected)
			)
		end
		local refusal = Evidence.problem(
			policy,
			assert(report),
			if selectPaths then selectPaths(repo, paths, base, tip) else paths,
			changes,
			files,
			folder,
			lane
		)
		if refusal then
			error(refusal, 0)
		end
		return report
	end
end

return table.freeze(Evidence)
