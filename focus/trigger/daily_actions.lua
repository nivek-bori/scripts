-- Daily scheduling checks calendar state, then dispatches the selected definitions.
return function(host)
  local clock = host.clock
  local fire = {
    parameters = {},
    outputs = { fired = "boolean, true when daily actions were dispatched" },
    code = function()
      if not clock or host.unavailable() then return false end
      return host.dispatch()
    end,
  }
  local check = {
    parameters = {},
    outputs = { fired = "boolean, true when the scheduled actions were due and dispatched" },
    code = function()
      if not clock or not host.hasActions or host.unavailable() then return false end
      local now = host.now()
      if not clock.due(now) then return false end
      clock.fired(now)
      return host.fire()
    end,
  }
  return fire, check
end
