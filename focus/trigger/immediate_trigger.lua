-- Compatibility facade for the original immediate trigger.
local root = debug.getinfo(1, "S").source:match("^@(.+)/[^/]+$") or "."
local makeTrigger = dofile(root .. "/grace_trigger.lua")

return function() return makeTrigger(nil, "immediate") end
