-- Tests trigger/time_trigger.lua: when it is due, what it remembers, and how it describes the next time.
-- Pure: hs is nil while it loads and runs. Run from the repository root.
local env = setmetatable({ hs = nil }, { __index = function(_, key)
  if key == "hs" then error("time_trigger touched hs") end
  return _G[key]
end })
local factory = assert(loadfile("trigger/time_trigger.lua", "t", env))()

local function check(condition, message)
  if not condition then error(message or "check failed", 2) end
end

local SCHEDULE = { on = true, at = "14:45", days = "weekdays" }
local EVERY_DAY = { on = true, at = "14:45", days = "every day" }

local function memory(initial)
  local m = { value = initial, saves = {} }
  m.load = function() return m.value end
  m.save = function(v) m.value = v; m.saves[#m.saves + 1] = v end
  return m
end

-- 14 to 20 December 2026: Monday the 14th to Sunday the 20th. wday: 1 is Sunday.
local function at(day, hour, min)
  return { year = 2026, month = 12, day = day, hour = hour, min = min, sec = 0, wday = (day - 13) % 7 + 1 }
end
check(at(14, 0, 0).wday == 2 and at(18, 0, 0).wday == 6 and at(19, 0, 0).wday == 7 and at(20, 0, 0).wday == 1,
  "the test calendar is right")

-- name and action
local m = memory()
local clock = factory(SCHEDULE, m)
check(clock.name == "time_trigger", "name")
check(clock.action == nil, "the schedule contains no action selection")
check(#m.saves == 0, "nothing saved at creation")

-- Monday to Friday: 14:44 false, 14:45 true, 23:59 true
for day = 14, 18 do
  local c = factory(SCHEDULE, memory())
  check(c.due(at(day, 14, 44)) == false, "day " .. day .. " 14:44 is not due")
  check(c.due(at(day, 14, 45)) == true, "day " .. day .. " 14:45 is due")
  check(c.due(at(day, 23, 59)) == true, "day " .. day .. " 23:59 is due")
  check(c.due(at(day, 0, 0)) == false, "day " .. day .. " midnight is not due")
end

-- Saturday and Sunday: false with weekdays, true with every day
for _, day in ipairs({ 19, 20 }) do
  check(factory(SCHEDULE, memory()).due(at(day, 15, 0)) == false, "day " .. day .. " is not a weekday")
  local c = factory(EVERY_DAY, memory())
  check(c.due(at(day, 14, 44)) == false, "every day: day " .. day .. " 14:44 not due")
  check(c.due(at(day, 14, 45)) == true, "every day: day " .. day .. " 14:45 due")
end

-- fired: saves the day, then false again that day; true the next weekday
m = memory()
clock = factory(SCHEDULE, m)
check(clock.due(at(15, 14, 50)), "Tuesday due")
clock.fired(at(15, 14, 50))
check(#m.saves == 1 and m.saves[1] == "2026-12-15", "fired saves the day: " .. tostring(m.saves[1]))
check(clock.due(at(15, 14, 51)) == false and clock.due(at(15, 23, 59)) == false, "not due again that day")
check(clock.due(at(16, 14, 44)) == false, "Wednesday before the time")
check(clock.due(at(16, 14, 45)) == true, "Wednesday at the time")

-- Friday fired: the weekend is skipped, Monday is due
m = memory()
clock = factory(SCHEDULE, m)
clock.fired(at(18, 15, 0))
check(clock.due(at(19, 15, 0)) == false and clock.due(at(20, 15, 0)) == false, "weekend not due")
check(clock.due({ year = 2026, month = 12, day = 21, hour = 14, min = 45, sec = 0, wday = 2 }) == true, "Monday due")

-- A saved day is remembered across a new clock (a reload)
check(factory(SCHEDULE, memory("2026-12-15")).due(at(15, 16, 10)) == false, "saved today: not due after a reload")
check(factory(SCHEDULE, memory("2026-12-14")).due(at(15, 16, 10)) == true, "saved yesterday: due")

-- A malformed saved day counts as never fired
for _, bad in ipairs({ 20261215, "2026-12-5", "today", "", true, { "2026-12-15" }, "2026-12-15 " }) do
  check(factory(SCHEDULE, memory(bad)).due(at(15, 14, 45)) == true, "malformed saved day " .. tostring(bad) .. " ignored")
end

-- Without memory it still works for this session
clock = factory(SCHEDULE, nil)
clock.fired(at(15, 14, 45))
check(clock.due(at(15, 15, 0)) == false, "no memory: remembered in this session")

-- next: today, tomorrow, a day name, and done for today
clock = factory(SCHEDULE, memory())
check(clock.next(at(15, 9, 0)) == "today at 2:45 PM", "today: " .. clock.next(at(15, 9, 0)))
check(clock.next(at(15, 16, 0)) == "today at 2:45 PM", "today, due now: " .. clock.next(at(15, 16, 0)))
check(clock.next(at(19, 9, 0)) == "Monday at 2:45 PM", "Saturday: " .. clock.next(at(19, 9, 0)))
check(clock.next(at(20, 9, 0)) == "tomorrow at 2:45 PM", "Sunday: " .. clock.next(at(20, 9, 0)))
clock.fired(at(15, 14, 45))
check(clock.next(at(15, 15, 0)) == "done for today, next Wednesday at 2:45 PM", "done Tuesday: " .. clock.next(at(15, 15, 0)))
clock.fired(at(18, 14, 45))
check(clock.next(at(18, 15, 0)) == "done for today, next Monday at 2:45 PM", "done Friday: " .. clock.next(at(18, 15, 0)))
local daily = factory(EVERY_DAY, memory())
daily.fired(at(19, 15, 0))
check(daily.next(at(19, 15, 0)) == "done for today, next Sunday at 2:45 PM", "every day: " .. daily.next(at(19, 15, 0)))

-- 12-hour times without a leading zero
local function nextAt(time) return factory({ on = true, at = time, days = "every day" }, nil).next(at(15, 0, 0)) end
check(nextAt("09:05") == "today at 9:05 AM", nextAt("09:05"))
check(nextAt("00:00") == "today at 12:00 AM", nextAt("00:00"))
check(nextAt("12:30") == "today at 12:30 PM", nextAt("12:30"))
check(nextAt("23:59") == "today at 11:59 PM", nextAt("23:59"))

print("PASS trigger/tests/time_trigger.lua")
