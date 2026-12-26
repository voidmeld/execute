--!strict

export type Size = { width: number, height: number }
export type Capture = {
	view: string,
	path: string,
	kind: string,
	width: number?,
	height: number?,
	fps: number?,
	meanLuma: number?,
	maxLuma: number?,
	hudOverlapPx: number?,
	terminalSnap: boolean?,
}
export type Packet = { revision: string, captures: { Capture }, extraChecks: { [string]: boolean }? }
export type Budget = {
	maxLuma: number?,
	minLuma: number?,
	maxHudOverlapPx: number?,
	minFps: number?,
	rejectTerminalSnap: boolean?,
}
export type Contract = {
	expectedRevision: string,
	requiredViews: { string },
	requiredClips: { string }?,
	viewSizes: { [string]: Size }?,
	budget: Budget?,
	requiredChecks: { string }?,
}
export type Finding = { code: string, view: string?, detail: string }
export type Result = { ready: boolean, findings: { Finding } }

local JudgeGate = {}

local function add(findings: { Finding }, code: string, view: string?, detail: string)
	table.insert(findings, { code = code, view = view, detail = detail })
end

function JudgeGate.packet(revision: string, captures: { Capture }, extraChecks: { [string]: boolean }?): Packet
	return { revision = revision, captures = captures, extraChecks = extraChecks }
end

function JudgeGate.validate(packet: Packet, contract: Contract, exists: (string) -> boolean): Result
	local findings: { Finding } = {}
	if packet.revision ~= contract.expectedRevision then
		add(
			findings,
			"revision-mismatch",
			nil,
			("packet revision %s does not match expected %s"):format(packet.revision, contract.expectedRevision)
		)
	end
	local seenStills: { [string]: boolean } = {}
	local seenClips: { [string]: boolean } = {}
	local budget = contract.budget
	local viewSizes = contract.viewSizes
	for _, capture in packet.captures do
		local fileExists = exists(capture.path)
		if not fileExists then
			add(findings, "missing-file", capture.view, "capture file missing: " .. capture.path)
		end
		if capture.kind == "still" or capture.kind == "frame" then
			if fileExists then
				seenStills[capture.view] = true
			end
		elseif capture.kind == "clip" then
			if fileExists then
				seenClips[capture.view] = true
			end
		else
			add(findings, "invalid-kind", capture.view, "unsupported capture kind: " .. capture.kind)
		end
		if viewSizes then
			local expected = viewSizes[capture.view]
			if expected then
				if capture.width ~= expected.width or capture.height ~= expected.height then
					add(
						findings,
						"viewport-size",
						capture.view,
						("got %sx%s, expected %dx%d"):format(
							tostring(capture.width or "nil"),
							tostring(capture.height or "nil"),
							expected.width,
							expected.height
						)
					)
				end
			end
		end
		if budget then
			if budget.maxLuma ~= nil then
				local peak = capture.maxLuma
				local mean = capture.meanLuma
				if (peak ~= nil and peak > budget.maxLuma) or (mean ~= nil and mean > budget.maxLuma) then
					local value = if peak ~= nil and peak > budget.maxLuma then peak else assert(mean)
					add(
						findings,
						"luma-high",
						capture.view,
						("luma %.4f exceeds %.4f limit"):format(value, budget.maxLuma)
					)
				end
			end
			if budget.minLuma ~= nil and capture.meanLuma ~= nil and capture.meanLuma < budget.minLuma then
				add(
					findings,
					"luma-low",
					capture.view,
					("mean luma %.4f below %.4f floor"):format(capture.meanLuma, budget.minLuma)
				)
			end
			if
				budget.maxHudOverlapPx ~= nil
				and capture.hudOverlapPx ~= nil
				and capture.hudOverlapPx > budget.maxHudOverlapPx
			then
				add(
					findings,
					"hud-overlap",
					capture.view,
					("HUD overlap %.1f px exceeds %.1f px limit"):format(capture.hudOverlapPx, budget.maxHudOverlapPx)
				)
			end
			if budget.minFps ~= nil and capture.kind == "clip" then
				if capture.fps == nil or capture.fps < budget.minFps then
					add(
						findings,
						"low-fps",
						capture.view,
						("clip fps %s below %.1f floor"):format(tostring(capture.fps or "nil"), budget.minFps)
					)
				end
			end
			if budget.rejectTerminalSnap == true and capture.terminalSnap == true then
				add(findings, "terminal-snap", capture.view, "capture ends with a camera snap: " .. capture.path)
			end
		end
	end
	for _, view in contract.requiredViews do
		if not seenStills[view] then
			add(findings, "missing-view", view, "missing required still capture")
		end
	end
	for _, view in contract.requiredClips or {} do
		if not seenClips[view] then
			add(findings, "missing-clip", view, "missing required clip capture")
		end
	end
	for _, name in contract.requiredChecks or {} do
		local ok = packet.extraChecks ~= nil and packet.extraChecks[name] == true
		if not ok then
			add(findings, "failed-check", nil, "required check did not pass: " .. name)
		end
	end
	table.sort(findings, function(left: Finding, right: Finding): boolean
		if left.code ~= right.code then
			return left.code < right.code
		end
		local lv, rv = left.view or "", right.view or ""
		if lv ~= rv then
			return lv < rv
		end
		return left.detail < right.detail
	end)
	return { ready = #findings == 0, findings = findings }
end

function JudgeGate.format(result: Result): string
	if result.ready then
		return "judge-gate: ready"
	end
	local lines: { string } = { ("judge-gate: blocked (%d findings)"):format(#result.findings) }
	for _, finding in result.findings do
		local prefix = if finding.view then finding.view .. ": " else ""
		table.insert(lines, ("  [%s] %s%s"):format(finding.code, prefix, finding.detail))
	end
	return table.concat(lines, "\n")
end

return JudgeGate
