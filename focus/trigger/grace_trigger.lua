-- Compatibility facade for older callers. The grace action owns all timing.
local root = debug.getinfo(1, "S").source:match("^@(.+)/[^/]+$") or "."
local makeGrace = dofile(root .. "/../action_grace_period/action.lua")

return function(memory, mode)
  local grace = makeGrace({
    mode = mode,
    memory = type(memory) == "table" and memory or nil,
    expire = function() return true end,
  })
  return {
    name = grace.name,
    observe = function(sighting, now)
      return grace.observation.code({ is_distraction_open = sighting ~= nil, observed_at_ns = now, sighting = sighting })
    end,
    unconfirmed = function() grace.breakStretch(true) end,
    reset = grace.resetAction.code,
    remaining = grace.remaining,
  }
end
