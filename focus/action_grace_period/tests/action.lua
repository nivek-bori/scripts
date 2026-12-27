local NS = 1000000000
local MAX = 600 * NS
local makeGrace = dofile("action_grace_period/action.lua")
local runtime = dofile("action_registry.lua")()
local used, writes, saveFails, expiries = 0, 0, false, 0
local countdown = { showing = false }
function countdown.update(ns, running)
  countdown.showing, countdown.ns, countdown.running = true, ns, running
end
function countdown.hide() countdown.showing = false end
function countdown.isShowing() return countdown.showing end
function countdown.stop() countdown.stopped = true end
local lastSighting
local sighting = { url = "https://youtube.com/" }
local grace
local host = {
  memory = {
    load = function() return used end,
    save = function(value)
      writes = writes + 1
      if value == MAX then
        assert(not grace.allowsImpulse(1381 * NS), "persistence sees the buffer")
      end
      if saveFails then return false end
      used = value
    end,
  },
  countdown = countdown,
  expire = function(seen)
    expiries = expiries + 1
    lastSighting = seen
    if expiries == 1 then
      assert(not grace.allowsImpulse(1381 * NS), "expiry dispatch sees the buffer")
    end
    return true
  end,
}
grace = makeGrace(host)
runtime.register("grace_period", grace.observation)
runtime.register("reset_grace_period", grace.resetAction)
local function observe(open, time, status, seen)
  return runtime.call("grace_period", {
    is_distraction_open = open, observed_at_ns = time * NS, status = status, sighting = seen,
  })
end

assert(not grace.allowsImpulse(0), "unused grace suppresses impulse")
assert(not observe(true, 0, "distraction", sighting))
assert(countdown.showing and countdown.ns == MAX and countdown.running)
assert(not observe(true, 119))
assert(used == 119 * NS and grace.remaining() == 481 * NS)
assert(not observe(false, 500, "unconfirmed"))
assert(countdown.showing and countdown.ns == 481 * NS and not countdown.running)
assert(not observe(true, 600) and grace.remaining() == 481 * NS)
assert(not observe(true, 601) and grace.remaining() == 480 * NS)
assert(not observe(true, 600) and grace.remaining() == 480 * NS, "out-of-order time is not double counted")
assert(not observe(false, 700, "preview"))
assert(not countdown.showing and used == 120 * NS, "a broken stretch flushes confirmed use")
assert(not observe(true, 800) and grace.remaining() == 480 * NS)
assert(not observe(false, 900, "paused"))
assert(not observe(true, 901) and grace.remaining() == 480 * NS)
assert(not observe(true, 1380) and grace.remaining() == NS)
assert(not grace.allowsImpulse(1381 * NS), "remaining grace suppresses impulse, even on the tick that will exhaust it")
assert(grace.remaining() == NS and expiries == 0, "the query neither charges grace nor dispatches")
assert(observe(true, 1381, "distraction", sighting))
assert(expiries == 1 and lastSighting == sighting and used == MAX and not countdown.showing)
assert(not grace.allowsImpulse(1381 * NS), "the expiry instant is suppressed")
local before = writes
assert(not observe(true, 1382) and expiries == 1 and writes == before)
assert(not observe(false, 1383, "unconfirmed"))
assert(observe(true, 1384) and expiries == 2 and used == MAX and lastSighting == nil)
assert(not observe(false, 1385, "paused"))
assert(not grace.allowsImpulse(1386 * NS - 1000000), "4.999 seconds is suppressed")
assert(not grace.allowsImpulse(1386 * NS), "exactly five seconds is suppressed")
assert(grace.allowsImpulse(1386 * NS + 1), "new stretches and pauses do not restart the buffer")

local reloaded = makeGrace({
  memory = host.memory, now = function() return 2000 * NS end, expire = host.expire, resumed = true,
})
assert(reloaded.remaining() == 0, "exhaustion survives reload")
assert(not reloaded.allowsImpulse(2005 * NS), "restored buffer starts at construction")
assert(reloaded.allowsImpulse(2005 * NS + 1))

-- A launch uses grace up and saves it; impulse waits for the first visit's consequences, however late.
local launchUsed, launchExpiries = 120 * NS, 0
local launchMemory = { load = function() return launchUsed end, save = function(value) launchUsed = value end }
local launched = makeGrace({
  memory = launchMemory, now = function() return 0 end, exhausted = true, resumed = false,
  expire = function() launchExpiries = launchExpiries + 1; return true end,
})
assert(launched.remaining() == 0 and launchUsed == MAX and launchExpiries == 0, "a launch exhausts and saves grace")
assert(not launched.allowsImpulse(100 * NS), "impulse never comes before the consequences")
assert(launched.observation.code({ is_distraction_open = true, observed_at_ns = 100 * NS }), "the first visit expires")
assert(launchExpiries == 1 and not launched.allowsImpulse(105 * NS) and launched.allowsImpulse(105 * NS + 1))
local later = makeGrace({ memory = launchMemory, now = function() return 0 end, expire = host.expire })
assert(not later.allowsImpulse(100 * NS), "a reload before the first visit keeps waiting")

saveFails = true
assert(not runtime.call("reset_grace_period"))
assert(used == MAX and grace.remaining() == MAX, "refill is retained in memory pending persistence")
assert(not grace.allowsImpulse(1400 * NS), "refilled grace suppresses impulse even while persistence is pending")
saveFails = false
assert(not observe(false, 1385, "clear") and used == 0, "failed refill is retried on a clear observation")
assert(not observe(true, 2000))
assert(not observe(true, 2001))
grace.stop()
assert(countdown.stopped and used == NS and makeGrace(host).remaining() == MAX - NS, "stop flushes recent use")

local attempts = 0
local retry = makeGrace({
  memory = { load = function() return MAX end },
  expire = function(_, completed)
    attempts = attempts + 1
    if attempts == 1 then return false end
    if attempts == 2 then
      completed.redirect = true
      error("failed before activation completed")
    end
    assert(completed.redirect, "consequences completed before an error stay recorded for this stretch")
    return true
  end,
})
local confirmed = { is_distraction_open = true, observed_at_ns = 0 }
assert(not retry.observation.code(confirmed), "failed dispatch remains retryable")
assert(not retry.allowsImpulse(0), "the first dispatch starts the buffer, even when it fails")
confirmed.observed_at_ns = 2 * NS
assert(not pcall(retry.observation.code, confirmed), "unexpected dispatch errors propagate")
confirmed.observed_at_ns = 5 * NS
assert(retry.observation.code(confirmed), "the following confirmed observation retries")
assert(not retry.observation.code(confirmed) and attempts == 3, "successful retry latches the stretch")
assert(retry.allowsImpulse(5 * NS + 1), "dispatch retries keep the first exhaustion timestamp")

local immediate = makeGrace({ mode = "immediate", expire = host.expire })
before = expiries
assert(not immediate.observation.code({ is_distraction_open = false, observed_at_ns = 0 }))
assert(immediate.observation.code({ is_distraction_open = true, observed_at_ns = 1 }))
assert(immediate.observation.code({ is_distraction_open = true, observed_at_ns = 2 }))
assert(immediate.allowsImpulse(2), "immediate mode always allows impulse")
assert(expiries == before + 2 and immediate.remaining == nil)
print("PASS grace action: timing, pauses, countdown, persistence and immediate mode")
