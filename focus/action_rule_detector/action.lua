-- Interpret browser observations, run entry actions, then forward use to grace.
return function(host)
  local entry, acknowledgeNext
  local definition = {
    parameters = {},
    outputs = { status = "detection status", fired = "whether grace fired a consequence" },
    code = function()
      local status = host.inactiveReason()
      local sighting
      if not status then
        local ok
        ok, sighting, status = pcall(host.read)
        if not ok then
          host.log("could not read the rule state: %s", tostring(sighting))
          sighting, status = nil, "unconfirmed"
        end
      end
      status = status or (sighting and "distraction" or "clear")
      local confirmed = status == "distraction" and sighting ~= nil
      local entered = false
      if confirmed and host.onEntry then
        local key = table.concat({ tostring(sighting.pid or ""), tostring(sighting.tabID or ""),
          tostring(sighting.host or sighting.url or "") }, "\n")
        if acknowledgeNext then entry, acknowledgeNext = key, false end
        if key ~= entry then
          local started, complete = host.onEntry(sighting)
          entered = started == true
          if entered and complete ~= false then entry = key end
        end
      elseif status == "clear" then
        entry = nil
      end
      -- Entry actions may acquire a lock synchronously; their time is never charged as use.
      local gated = host.inactiveReason() ~= nil
      local fired = host.observe({
        is_distraction_open = confirmed and not gated, observed_at_ns = host.now(),
        status = status, sighting = confirmed and sighting or nil,
      })
      return { status = status, fired = entered or fired == true }
    end,
  }
  function definition.resetEntry() entry, acknowledgeNext = nil, false end
  function definition.acknowledgeNext() acknowledgeNext = true end
  return definition
end
