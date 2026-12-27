-- Fires once a day at a set time on the chosen days, or as soon after as the Mac is awake that day.
-- Pure: the engine passes the time as an os.date("*t") table; memory keeps the last day it fired.
local DAY_NAMES = { "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday" }

local function dayOf(t) return string.format("%04d-%02d-%02d", t.year, t.month, t.day) end

local function isDay(value) return type(value) == "string" and value:match("^%d%d%d%d%-%d%d%-%d%d$") ~= nil end

-- 14:45 -> "2:45 PM": 12-hour, no leading zero.
local function clockText(minutes)
  local hour, minute = minutes // 60, minutes % 60
  local suffix = hour < 12 and "AM" or "PM"
  hour = hour % 12
  if hour == 0 then hour = 12 end
  return string.format("%d:%02d %s", hour, minute, suffix)
end

return function(schedule, memory)   -- schedule: config.time_trigger (time and days only); memory: { load = fn, save = fn } or nil
  if type(memory) ~= "table" then memory = nil end
  local hour, minute = tostring(schedule.at):match("^(%d%d):(%d%d)$")
  local at = tonumber(hour) * 60 + tonumber(minute)
  local everyDay = schedule.days == "every day"
  local clock = { name = "time_trigger"}

  local saved = memory and memory.load()
  local lastDay = isDay(saved) and saved or nil      -- anything malformed counts as never fired

  local function chosen(wday) return everyDay or (wday >= 2 and wday <= 6) end   -- wday 1 is Sunday

  function clock.due(t)
    return chosen(t.wday) and t.hour * 60 + t.min >= at and dayOf(t) ~= lastDay
  end

  function clock.fired(t)
    lastDay = dayOf(t)
    if memory then memory.save(lastDay) end
  end

  function clock.next(t)
    local when = " at " .. clockText(at)
    local doneToday = dayOf(t) == lastDay
    if chosen(t.wday) and not doneToday then return "today" .. when end
    for ahead = 1, 7 do
      local wday = (t.wday - 1 + ahead) % 7 + 1
      if chosen(wday) then
        if doneToday then return "done for today, next " .. DAY_NAMES[wday] .. when end
        return (ahead == 1 and "tomorrow" or DAY_NAMES[wday]) .. when
      end
    end
  end

  return clock
end
