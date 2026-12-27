-- Owns the interval timer. The action runtime owns dispatch and parameter validation.
return function(spec, call, makeTimer, onError)
  local timer
  local scheduler = {}

  function scheduler.start()
    if timer then return timer end
    local current
    current = makeTimer(spec.interval, function()
      if timer ~= current then return end
      local ok, result = pcall(call, spec.action, spec.parameters)
      if not ok and onError then onError(result) end
    end)
    timer = current
    current:start()
    return current
  end

  function scheduler.stop()
    local current = timer
    timer = nil
    if current then current:stop() end
  end

  return scheduler
end
