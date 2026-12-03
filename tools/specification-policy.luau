--!strict

local create = require("@verify/src/checks/specification-lint")
local Consumer = require("@verify/src/consumer")
return create(Consumer.generic, true)
