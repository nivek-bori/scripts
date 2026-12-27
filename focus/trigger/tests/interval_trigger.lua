local create = dofile('trigger/interval_trigger.lua')
local timers, calls, errors = {}, {}, {}
local fail = false
local function makeTimer(seconds, callback)
  local t = { seconds = seconds, callback = callback }
  function t:start() self.running = true; return self end
  function t:stop() self.running = false end
  timers[#timers + 1] = t
  return t
end
local params = { enabled = true }
local scheduler = create({ interval = 1, action = 'detector', parameters = params }, function(name, p)
  if fail then error('dispatch failed') end
  calls[#calls + 1] = { name, p }
end, makeTimer, function(err) errors[#errors + 1] = err end)
local first = scheduler.start()
assert(first.running and first.seconds == 1)
assert(scheduler.start() == first and #timers == 1, 'start is idempotent')
first.callback()
assert(#calls == 1 and calls[1][1] == 'detector' and calls[1][2] == params)
fail = true
first.callback()
assert(#errors == 1 and errors[1]:find('dispatch failed', 1, true))
fail = false
scheduler.stop()
first.callback()
assert(not first.running and #calls == 1, 'queued callback after stop cannot execute')
local second = scheduler.start()
assert(second ~= first and second.running)
first.callback()
assert(#calls == 1, 'old generation cannot execute after restart')
second.callback()
assert(#calls == 2)
scheduler.stop()
scheduler.stop()
print('PASS interval trigger: dispatch, errors, stop, restart, stale callbacks')
