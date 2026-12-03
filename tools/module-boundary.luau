--!strict

local create = require("@verify/src/checks/boundary-lint")
local config = require("./checks-config")
return create({ config.boundary })
