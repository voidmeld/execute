--!strict
local Base = require("./cloud-credentials")
type Request = Base.Request
type CredentialReceipt = Base.CredentialReceipt
local MAX_SCOPE_RESOURCES = 16
local MIN_NONCE_LENGTH = 32
local MIN_COMMIT_LENGTH = 7
local MAX_COMMIT_LENGTH = 64
local ASSET_SCOPE = "asset"
local PERMISSION_SCOPE = "asset-permissions"
local WILDCARD = "*"
local RESOURCE_IDENTIFIERS = { "userIds", "groupIds", "universeIds" }
local SCOPE_OPTIONAL: { [string]: boolean } = {
	operations = true,
	userIds = true,
	groupIds = true,
	universeIds = true,
	universeDatastores = true,
	resource = true,
}
type Requirement = {
	operation: string,
	expectedAuthorizedUserId: number,
	requiredGroupId: string,
	nonce: string,
	freezeCommit: string,
	nowEpoch: number?,
}
local function requirementOf(value: unknown): Requirement?
	local record = Base.view(value)
	if record == nil then
		return nil
	end
	local fields = record.fields
	local operation, group, nonce, commit = fields.operation, fields.requiredGroupId, fields.nonce, fields.freezeCommit
	local user, now = Base.whole(fields.expectedAuthorizedUserId), Base.whole(fields.nowEpoch)
	if
		type(operation) ~= "string"
		or user == nil
		or user <= 0
		or type(group) ~= "string"
		or group:match("^[1-9]%d*$") == nil
		or type(nonce) ~= "string"
		or nonce:match("^[a-f0-9]+$") == nil
		or #nonce < MIN_NONCE_LENGTH
		or type(commit) ~= "string"
		or commit:match("^[a-f0-9]+$") == nil
		or #commit < MIN_COMMIT_LENGTH
		or #commit > MAX_COMMIT_LENGTH
		or (fields.nowEpoch ~= nil and now == nil)
	then
		return nil
	end
	return {
		operation = operation,
		expectedAuthorizedUserId = user,
		requiredGroupId = group,
		nonce = nonce,
		freezeCommit = commit,
		nowEpoch = now,
	}
end
local function scopesByName(value: unknown): ({ [string]: { [string]: unknown } }?, string?)
	local scopes, problem = Base.records(value)
	if scopes == nil then
		return nil, problem
	end
	local byName: { [string]: { [string]: unknown } } = {}
	for _, scope in scopes do
		local name = scope.fields.name
		if not Base.exact(scope, { name = true }, SCOPE_OPTIONAL) or type(name) ~= "string" or name == "" then
			return nil, "scope_malformed"
		elseif byName[name] ~= nil then
			return nil, "scope_duplicated"
		end
		byName[name] = scope.fields
	end
	return byName, nil
end
local function operationsOf(
	scope: { [string]: unknown },
	prefix: string,
	optional: { [string]: boolean },
	required: { string },
	allowed: { [string]: boolean }
): ({ string }?, string)
	if not Base.api.exactFields(scope, { name = true, operations = true }, optional) then
		return nil, prefix .. "_scope_fields_unexpected"
	end
	local operations = Base.strings(scope.operations, Base.MAX_SCOPE_OPERATIONS)
	if operations == nil or #operations < 1 then
		return nil, prefix .. "_scope_operations_malformed"
	end
	for _, operation in required do
		if not table.find(operations, operation) then
			return nil, prefix .. "_scope_operation_missing"
		end
	end
	for _, granted in operations do
		if not allowed[granted] then
			return nil, prefix .. "_scope_operations_excessive"
		end
	end
	return operations, ""
end
local function assetTarget(scope: { [string]: unknown }, groupId: string): string?
	if scope.userIds ~= nil then
		local users = Base.strings(scope.userIds, MAX_SCOPE_RESOURCES)
		if users == nil then
			return "asset_scope_user_ids_malformed"
		elseif table.find(users, WILDCARD) then
			return "user_owned_fallback_wildcard"
		elseif #users > 0 then
			return "user_owned_fallback_possible"
		end
	end
	if scope.groupIds == nil then
		return "creator_target_absent"
	end
	local groups = Base.strings(scope.groupIds, MAX_SCOPE_RESOURCES)
	if groups == nil or #groups < 1 then
		return "asset_scope_group_ids_malformed"
	elseif table.find(groups, WILDCARD) then
		return "group_wildcard"
	elseif #groups ~= 1 or groups[1] ~= groupId then
		return "group_target_mismatch"
	end
	return nil
end
local function breadth(byName: { [string]: { [string]: unknown } }, permissions: boolean): string?
	for name, scope in byName do
		if name ~= ASSET_SCOPE and (not permissions or name ~= PERMISSION_SCOPE) then
			continue
		end
		if scope.universeDatastores ~= nil then
			return "scope_resource_unverifiable"
		end
		for _, identifier in RESOURCE_IDENTIFIERS do
			if scope[identifier] ~= nil then
				local items = Base.strings(scope[identifier], MAX_SCOPE_RESOURCES)
				if items == nil or table.find(items, WILDCARD) then
					return "scope_wildcard_resource"
				end
			end
		end
	end
	return nil
end
local function assetScope(
	introspection: unknown,
	rawRequirement: unknown,
	operators: { [number]: string }
): (CredentialReceipt?, string)
	local requirement = requirementOf(rawRequirement)
	if requirement == nil then
		return nil, "requirement_invalid"
	end
	local permissions = requirement.operation == "grant_asset_universe_use"
	if not permissions and requirement.operation ~= "upload_asset" then
		return nil, "operation_unsupported"
	elseif Base.view(introspection) == nil then
		return nil, "response_not_object"
	end
	local key = Base.keyRecord(introspection)
	if key == nil then
		return nil, "response_fields_unexpected"
	elseif type(key.name) ~= "string" then
		return nil, "response_name_invalid"
	end
	local problem = Base.keyProblem(key, requirement.expectedAuthorizedUserId, requirement.nowEpoch)
	if problem ~= nil then
		return nil, problem
	end
	local byName, scopesProblem = scopesByName(key.scopes)
	if byName == nil then
		return nil, scopesProblem or "scopes_malformed"
	end
	local uploadScope = byName[ASSET_SCOPE]
	if uploadScope == nil then
		return nil, "asset_scope_missing"
	end
	local assetOperations, assetProblem = operationsOf(
		uploadScope,
		"asset",
		{ userIds = true, groupIds = true },
		if permissions then { "write", "read" } else { "write" },
		{ read = true, write = true }
	)
	if assetOperations == nil then
		return nil, assetProblem
	end
	local permissionOperations: { string }? = nil
	if permissions then
		local permissionScope = byName[PERMISSION_SCOPE]
		if permissionScope == nil then
			return nil, "permission_scope_missing"
		end
		local permissionProblem: string
		permissionOperations, permissionProblem = operationsOf(
			permissionScope,
			"permission",
			{},
			{ "write" },
			{ write = true }
		)
		if permissionOperations == nil then
			return nil, permissionProblem
		end
	end
	local target = assetTarget(uploadScope, requirement.requiredGroupId) or breadth(byName, permissions)
	if target ~= nil then
		return nil, target
	end
	local user = requirement.expectedAuthorizedUserId
	return {
		schemaVersion = 1,
		decision = Base.api.DECISION,
		proofSource = Base.api.PROOF_SOURCE,
		operation = requirement.operation,
		nonce = requirement.nonce,
		freezeCommit = requirement.freezeCommit,
		operator = operators[user],
		authorizedUserId = user,
		creatorTargetExplicit = true,
		creatorType = "Group",
		creatorId = requirement.requiredGroupId,
		userOwnedFallbackPossible = false,
		groupScopes = { requirement.requiredGroupId },
		assetOperations = assetOperations,
		permissionOperations = permissionOperations,
	},
		"credential scope is bound to the required group by key introspection"
end
local function introspectAssetScope(
	apiKey: string,
	request: Request,
	requirement: unknown,
	operators: { [number]: string }
): (CredentialReceipt?, string)
	if apiKey == "" then
		return nil, "introspection_deps_invalid"
	end
	local introspected, response = Base.introspect(apiKey, request)
	if not introspected then
		return nil, "introspection_request_failed"
	end
	local decoded = Base.api.decode(response)
	if decoded == nil then
		return nil, "introspection_response_undecodable"
	end
	return assetScope(decoded, requirement, operators)
end
return { assetScope = assetScope, introspectAssetScope = introspectAssetScope }
