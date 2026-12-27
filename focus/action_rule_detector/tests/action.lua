local create = dofile('action_rule_detector/action.lua')
local observations, reads, logs = {}, 0, 0
local reason, sighting, status, fail, expired
local definition = create({
  inactiveReason = function() return reason end,
  read = function()
    reads = reads + 1
    if fail then error('browser unavailable') end
    return sighting, status
  end,
  now = function() return 42 end,
  log = function() logs = logs + 1 end,
  observe = function(p) observations[#observations + 1] = p; return expired end,
})
local function run(expected, isOpen)
  local result = definition.code({})
  local p = observations[#observations]
  assert(result.status == expected and p.status == expected)
  assert(p.is_distraction_open == isOpen and p.observed_at_ns == 42)
  return result, p
end
status = 'clear'
run('clear', false)
sighting, status = { host = 'youtube.com' }, 'distraction'
expired = true
local result, p = run('distraction', true)
assert(result.fired and p.sighting == sighting)
status = 'unconfirmed'
expired = false
result, p = run('unconfirmed', false)
assert(not result.fired and p.sighting == nil, 'unreadable state cannot forward a stale sighting')
fail = true
run('unconfirmed', false)
assert(logs == 1)
for _, inactive in ipairs({ 'paused', 'preview', 'locked_down' }) do
  reason = inactive
  local before = reads
  run(inactive, false)
  assert(reads == before, 'inactive detector must not read browser')
end
reason, fail, status, sighting = nil, false, nil, nil
run('clear', false)
assert(#observations == 8, 'every invocation forwards an observation')
print('PASS rule detector: boolean observations, unreadable state, inactive gates')

-- Entry actions pause grace while held and latch the acknowledged browser entry.
do
  local held, calls, failStart = false, 0, false
  local status, seen = 'distraction', { pid = 7, tabID = 'one', host = 'youtube.com' }
  local observation
  local detector = create({
    inactiveReason = function() return held and 'locked_down' or nil end,
    read = function() return seen, status end,
    now = function() return 0 end, log = function() end,
    observe = function(value) observation = value; return false end,
    onEntry = function()
      calls = calls + 1
      if failStart then return false end
      held = true
      return true
    end,
  })
  assert(detector.code().fired and calls == 1 and not observation.is_distraction_open)
  detector.code()
  assert(calls == 1, 'pending question never repeats')
  held = false
  detector.code()
  assert(calls == 1 and observation.is_distraction_open, 'answer allows same tab to accrue grace')
  status = 'unconfirmed'; detector.code()
  status = 'distraction'; detector.code()
  assert(calls == 1, 'unreadable state does not create another visit')
  status, seen = 'clear', nil; detector.code()
  status, seen = 'distraction', { pid = 7, tabID = 'one', host = 'youtube.com' }
  detector.code()
  assert(calls == 2, 'return after clear prompts again')
  held = false
  seen.tabID = 'two'; detector.code()
  assert(calls == 3, 'new distracting tab prompts')
  held, failStart = false, true
  detector.resetEntry(); detector.code(); detector.code()
  assert(calls == 5 and not held, 'failed start remains retryable')
end
print('PASS rule detector: immediate entry latch, grace pause, failed start retry')
