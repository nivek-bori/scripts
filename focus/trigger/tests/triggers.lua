-- Tests trigger/immediate_trigger.lua and trigger/grace_trigger.lua. Both are pure: no hs at all.
local env = setmetatable({ hs = setmetatable({}, { __index = function(_, k) error("trigger touched hs." .. k) end }) },
  { __index = _G })
local immediate = assert(loadfile("trigger/immediate_trigger.lua", "t", env))()
local grace = assert(loadfile("trigger/grace_trigger.lua", "t", env))()
local S = 1000000000
local yt = { rule = { domain = "youtube.com" }, url = "https://www.youtube.com/", host = "www.youtube.com", browser = "dia", pid = 1 }
local ig = { rule = { domain = "instagram.com" }, url = "https://instagram.com/", host = "instagram.com", browser = "dia", pid = 1 }

-- immediate_trigger
local t = immediate()
assert(t.name == "immediate_trigger")
assert(t.observe(yt, 0) == true, "immediate fires on a sighting")
assert(t.observe(nil, 0) == false, "immediate does not fire on nil")
t.unconfirmed(); t.reset()
assert(t.observe(yt, 1) == true, "immediate keeps firing")
assert(t.remaining == nil, "immediate_trigger has no allowance, so no remaining()")

-- A memory that records saves.
local function memory(initial)
  local m = { value = initial, saves = {} }
  m.load = function() return m.value end
  m.save = function(v) m.value = v; m.saves[#m.saves + 1] = v end
  return m
end

-- Feeds `seconds` of continuous sightings, one per second, starting at `start`. Returns the new clock and whether it fired.
local function watch(trigger, sighting, start, seconds)
  local fired
  for i = 0, seconds do fired = trigger.observe(sighting, (start + i) * S) end
  return start + seconds, fired
end

-- Time adds up across sites and separate visits; nil pauses without losing the total.
local m = memory()
t = grace(m)
assert(t.name == "grace_trigger")
local clock, fired = watch(t, yt, 0, 100)             -- 100 s on YouTube
assert(not fired)
assert(t.observe(nil, 101 * S) == false)              -- left; the gap is not counted
clock, fired = watch(t, ig, 1000, 100)                -- 100 s on Instagram, much later
assert(not fired)
assert(t.observe(nil, 1101 * S) == false)
clock, fired = watch(t, yt, 2000, 398)                 -- 598 s used
assert(not fired)
assert(t.observe(yt, 2399 * S) == false, "nothing at 599 s")
assert(t.observe(yt, 2400 * S) == true, "fires at 600 s")
assert(t.observe(yt, 2401 * S) == false, "an expired stretch fires once")
assert(t.observe(ig, 2402 * S) == false, "another listed site is the same stretch")
assert(t.observe(nil, 2403 * S) == false, "nil never fires")
assert(t.observe(yt, 5000 * S) == true, "still fires after a pause")

-- reset() returns the total to zero and saves zero.
t.reset()
assert(m.value == 0 and m.saves[#m.saves] == 0, "reset saves zero")
assert(t.observe(yt, 6000 * S) == false)
assert(t.observe(yt, 6599 * S) == false, "a fresh allowance after reset")
assert(t.observe(yt, 6600 * S) == true)

-- A switch from one site straight to another keeps counting.
t = grace(memory())
watch(t, yt, 0, 150)
assert(t.observe(ig, 151 * S) == false)
watch(t, ig, 151, 448)                                -- 599 s
assert(t.observe(ig, 600 * S) == true, "a switch between sites counts the whole time")

-- An unconfirmed() stretch is not counted.
t = grace(memory())
watch(t, yt, 0, 200)
t.unconfirmed()
t.unconfirmed()
assert(t.observe(yt, 500 * S) == false, "the unreadable stretch is left out")
watch(t, yt, 500, 399)                                -- 599 s
assert(t.observe(yt, 900 * S) == true)

-- A new trigger over the same memory continues from the saved total.
m = memory()
t = grace(m)
watch(t, yt, 0, 350)
t.observe(nil, 351 * S)
assert(m.value and m.value >= 345 * S and m.value <= 350 * S, "the total is saved (got " .. tostring(m.value) .. ")")
local again = grace(m)
assert(again.observe(yt, 9000 * S) == false)
local _, laterFired = watch(again, yt, 9000, 250)
assert(laterFired == true, "a reloaded trigger fires once the saved total plus new use reaches 600 s")

-- Saved values that are negative, NaN, not numbers, or too large are ignored or capped.
for _, bad in ipairs({ -5 * S, 0 / 0, "599000000000", { 1 }, true }) do
  t = grace(memory(bad))
  assert(t.observe(yt, 0) == false)
  assert(t.observe(yt, 599 * S) == false, "ignored saved value " .. tostring(bad))
  assert(t.observe(yt, 600 * S) == true)
end
local big = memory(10 ^ 15)
t = grace(big)
assert(t.observe(yt, 0) == true, "a saved value beyond the allowance is capped: fires at once")
t.reset()
assert(big.value == 0)
assert(t.observe(yt, 1) == false, "after the capped value is reset the full allowance applies")

-- memory.save is called no more than once per 5 s of use (plus at firing and at reset).
m = memory()
t = grace(m)
watch(t, yt, 0, 599)
assert(#m.saves <= 599 // 5 + 1, "saves at most every 5 s of use (got " .. #m.saves .. ")")
assert(#m.saves >= 50, "but does save as it goes (got " .. #m.saves .. ")")
local before = #m.saves
assert(t.observe(yt, 600 * S) == true)
assert(#m.saves == before + 1 and m.value == 600 * S, "saves at firing")
t.reset()
assert(#m.saves == before + 2, "saves at reset")
m = memory()
t = grace(m)
for i = 0, 60 do t.observe(yt, i * S); t.observe(nil, i * S + 1) end
assert(#m.saves == 0, "sightings with no time in between save nothing")

-- The duration is not reachable: no numeric field, and a number as the argument changes nothing.
t = grace(memory())
for key, value in pairs(t) do assert(type(value) ~= "number", "numeric field " .. tostring(key)) end
for _, arg in ipairs({ 1, 10 * S, 0 }) do
  t = grace(arg)
  for key, value in pairs(t) do assert(type(value) ~= "number", "numeric field " .. tostring(key)) end
  assert(t.observe(yt, 0) == false)
  assert(t.observe(yt, 599 * S) == false, "a number argument does not shorten the allowance")
  assert(t.observe(yt, 600 * S) == true, "a number argument does not lengthen the allowance")
end
t = grace()
assert(t.observe(yt, 0) == false and t.observe(yt, 600 * S) == true, "works without memory")

-- remaining(): the allowance left, for the countdown window.
m = memory()
t = grace(m)
assert(type(t.remaining) == "function", "grace_trigger has remaining()")
assert(t.remaining() == 600 * S, "starts at 10 minutes")
watch(t, yt, 0, 60)
assert(t.remaining() == 540 * S, "falls as time is used (got " .. tostring(t.remaining()) .. ")")
t.observe(nil, 61 * S)
assert(t.observe(yt, 500 * S) == false and t.remaining() == 540 * S, "time away is not taken off")
t.observe(yt, 500.5 * S)
assert(t.remaining() == 539.5 * S, "falls by fractions too")
t.unconfirmed()
t.observe(yt, 900 * S)
assert(t.remaining() == 539.5 * S, "an unconfirmed stretch is not taken off")
assert(t.observe(yt, 1439.5 * S) == true and t.remaining() == 0, "zero when it fires")
t.observe(yt, 2000 * S)
assert(t.remaining() == 0, "never below zero")
t.reset()
assert(t.remaining() == 600 * S, "back to 10 minutes after reset")
m = memory(420 * S)
assert(grace(m).remaining() == 180 * S, "previously saved use counts toward the longer allowance")
assert(grace(memory(10 ^ 15)).remaining() == 0, "a saved value beyond the allowance leaves zero")
assert(grace(memory(-5 * S)).remaining() == 600 * S, "a bad saved value leaves the full allowance")
assert(grace().remaining() == 600 * S, "works without memory")

print("PASS trigger/tests/triggers.lua")
