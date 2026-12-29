--!strict
local Base = require("./cloud-credentials")
type Request = Base.Request
type CredentialReceipt = Base.CredentialReceipt
local MAX_SCOPE_OPERATIONS = Base.MAX_SCOPE_OPERATIONS
local MAX_SCOPE_RESOURCES = Base.MAX_SCOPE_RESOURCES
local MIN_NONCE_LENGTH = Base.MIN_NONCE_LENGTH
local MIN_COMMIT_LENGTH = Base.MIN_COMMIT_LENGTH
local MAX_COMMIT_LENGTH = Base.MAX_COMMIT_LENGTH
local ASSET_SCOPE = Base.ASSET_SCOPE
local PERMISSION_SCOPE = Base.PERMISSION_SCOPE
local WILDCARD = Base.WILDCARD
local RESOURCE_IDENTIFIERS = Base.RESOURCE_IDENTIFIERS
local SCOPE_OPTIONAL = Base.SCOPE_OPTIONAL
local view = Base.view
local exact = Base.exact
local strings = Base.strings
local records = Base.records
local whole = Base.whole
local keyProblem = Base.keyProblem
local keyRecord = Base.keyRecord
local introspect = Base.introspect
local OpenCloud = {
	exactFields = Base.api.exactFields,
	decode = Base.api.decode,
	DECISION = Base.api.DECISION,
	PROOF_SOURCE = Base.api.PROOF_SOURCE,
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
	local record = view(value)
	if record == nil then
		return nil
	end
	local fields = record.fields
	local operation, group, nonce, commit = fields.operation, fields.requiredGroupId, fields.nonce, fields.freezeCommit
	local user, now = whole(fields.expectedAuthorizedUserId), whole(fields.nowEpoch)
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
	local scopes, problem = records(value)
	if scopes == nil then
		return nil, problem
	end
	local byName: { [string]: { [string]: unknown } } = {}
	for _, scope in scopes do
		local name = scope.fields.name
		if not exact(scope, { name = true }, SCOPE_OPTIONAL) or type(name) ~= "string" or name == "" then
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
	if not OpenCloud.exactFields(scope, { name = true, operations = true }, optional) then
		return nil, prefix .. "_scope_fields_unexpected"
	end
	local operations = strings(scope.operations, MAX_SCOPE_OPERATIONS)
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
		local users = strings(scope.userIds, MAX_SCOPE_RESOURCES)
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
	local groups = strings(scope.groupIds, MAX_SCOPE_RESOURCES)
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
				local items = strings(scope[identifier], MAX_SCOPE_RESOURCES)
				if items == nil or table.find(items, WILDCARD) then
					return "scope_wildcard_resource"
				end
			end
		end
	end
	return nil
end
function OpenCloud.assetScope(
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
	elseif view(introspection) == nil then
		return nil, "response_not_object"
	end
	local key = keyRecord(introspection)
	if key == nil then
		return nil, "response_fields_unexpected"
	elseif type(key.name) ~= "string" then
		return nil, "response_name_invalid"
	end
	local problem = keyProblem(key, requirement.expectedAuthorizedUserId, requirement.nowEpoch)
	if problem ~= nil then
		return nil, problem
	end
	local byName, scopesProblem = scopesByName(key.scopes)
	if byName == nil then
		return nil, scopesProblem or "scopes_malformed"
	end
	local assetScope = byName[ASSET_SCOPE]
	if assetScope == nil then
		return nil, "asset_scope_missing"
	end
	local assetOperations, assetProblem = operationsOf(
		assetScope,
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
	local target = assetTarget(assetScope, requirement.requiredGroupId) or breadth(byName, permissions)
	if target ~= nil then
		return nil, target
	end
	local user = requirement.expectedAuthorizedUserId
	return {
		schemaVersion = 1,
		decision = OpenCloud.DECISION,
		proofSource = OpenCloud.PROOF_SOURCE,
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
function OpenCloud.introspectAssetScope(
	apiKey: string,
	request: Request,
	requirement: unknown,
	operators: { [number]: string }
): (CredentialReceipt?, string)
	if apiKey == "" then
		return nil, "introspection_deps_invalid"
	end
	local introspected, response = introspect(apiKey, request)
	if not introspected then
		return nil, "introspection_request_failed"
	end
	local decoded = OpenCloud.decode(response)
	if decoded == nil then
		return nil, "introspection_response_undecodable"
	end
	return OpenCloud.assetScope(decoded, requirement, operators)
end
return { assetScope = OpenCloud.assetScope, introspectAssetScope = OpenCloud.introspectAssetScope }
