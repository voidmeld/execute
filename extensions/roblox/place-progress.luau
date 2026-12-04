--!strict
export type Progress<T> = {
	uploads: { T },
	transactions: { [string]: string }?,
	published: boolean?,
	phase: string?,
}

local function record<T>(
	plan: Progress<T>,
	published: boolean,
	uploads: { T }?,
	writes: { [string]: string }?,
	evidence: boolean
): boolean
	if uploads then
		plan.uploads = uploads
	end
	if writes then
		local transactions = plan.transactions or {}
		for path, hash in writes do
			transactions[path] = hash
		end
		plan.transactions = transactions
	end
	plan.published = published
	if not published and not evidence then
		return false
	end
	plan.phase = if published then "published" elseif #plan.uploads == 0 then "frozen" else "held"
	return true
end

local function checkpoint<T>(save: () -> (), verify: () -> T, observe: (T) -> ()): T
	save()
	local outcome = verify()
	observe(outcome)
	save()
	return outcome
end

local function incomplete<T>(plan: Progress<T>, targets: number): boolean
	return plan.published == false
		and (plan.phase == "held" or plan.phase == "frozen")
		and type(plan.uploads) == "table"
		and #plan.uploads < targets
end

return { record = record, checkpoint = checkpoint, incomplete = incomplete }
