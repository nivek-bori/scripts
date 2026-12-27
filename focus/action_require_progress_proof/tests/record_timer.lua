-- The record timer with a fake hs.canvas and a fake clock: placement, the elapsed label, Stop once, hide, failures.
-- Run from the repository root with Lua 5.4.
local root = assert(os.getenv("PWD"))
local passed = 0
local function check(name, condition)
  if not condition then error("FAIL: " .. name, 2) end
  passed = passed + 1
end

local clock = 0                                    -- nanoseconds
local canvases, timers = {}, {}
local canvasThrows = false
local frame = { x = 100, y = 25, w = 1440, h = 875 }

local function fakeCanvas(rect)
  local c = { rect = rect, elements = {}, shown = false, deleted = false }
  function c:appendElements(...)
    for _, element in ipairs({ ... }) do self.elements[#self.elements + 1] = element end
    return self
  end
  function c:level(value) self.levelValue = value; return self end
  function c:behavior(value) self.behaviorValue = value; return self end
  function c:clickActivating(value) self.clickActivatingValue = value; return self end
  function c:mouseCallback(fn) self.mouse = fn; return self end
  function c:canvasMouseEvents() self.draggable = true; return self end
  function c:elementAttribute(index, key, value)
    if value == nil then return self.elements[index][key] end
    self.elements[index][key] = value
    return self
  end
  function c:show() self.shown = true; return self end
  function c:delete() self.deleted = true end
  return c
end

hs = {
  canvas = {
    new = function(rect)
      if canvasThrows then error("canvas refused") end
      local c = fakeCanvas(rect)
      canvases[#canvases + 1] = c
      return c
    end,
    windowLevels = { status = 25, floating = 3 },
  },
  screen = {
    mainScreen = function() return { frame = function() return frame end } end,
    primaryScreen = function() return nil end,
  },
  styledtext = { validFont = function() return true end },
  drawing = { getTextDrawingSize = function() return { w = 55, h = 27 } end },
  timer = {
    absoluteTime = function() return clock end,
    doEvery = function(interval, fn)
      local t = { interval = interval, fn = fn, stopped = false }
      function t:stop() self.stopped = true end
      timers[#timers + 1] = t
      return t
    end,
  },
}
local printed = {}
print = function(...) printed[#printed + 1] = table.concat({ ... }, " ") end -- luacheck: ignore

local newTimer = dofile(root .. "/action_require_progress_proof/record_timer.lua")
local function tick() for _, t in ipairs(timers) do if not t.stopped then t.fn() end end end
local function textElement(c)
  for _, element in ipairs(c.elements) do if element.id == "time" then return element end end
end
local function stopElements(c)
  local found = {}
  for _, element in ipairs(c.elements) do if element.id == "stop" then found[#found + 1] = element end end
  return found
end

-- Placement: top right of the main screen's frame, 12 pt in, at the status level, on every Space.
local stops = 0
local timer = newTimer()
check("hidden before show", timer.isShowing() == false and timer.text() == nil)
check("show succeeds", timer.show(function() stops = stops + 1 end) == true)
local c = canvases[1]
check("one canvas", #canvases == 1 and c.shown)
check("12 pt from the top", c.rect.y == frame.y + 12)
check("12 pt from the right", c.rect.x + c.rect.w == frame.x + frame.w - 12)
check("about 38 tall", c.rect.h == 38)
check("about 136 wide", c.rect.w >= 120 and c.rect.w <= 150)
check("status level", c.levelValue == hs.canvas.windowLevels.status)
local behaviours = table.concat(c.behaviorValue, ",")
check("joins all Spaces and full screen", behaviours == "canJoinAllSpaces,fullScreenAuxiliary")
check("not click-activating", c.clickActivatingValue == false)
check("not draggable", c.draggable == nil)
check("dark background", c.elements[1].fillColor.hex == "#0A0A0A" and c.elements[1].strokeColor.hex == "#3D3D3D")
check("1 px border, radius 8", c.elements[1].strokeWidth == 1 and c.elements[1].roundedRectRadii.xRadius == 8)
check("red dot", c.elements[2].type == "circle" and c.elements[2].fillColor.hex == "#FF453A" and c.elements[2].radius == 4)
local time = textElement(c)
check("light digits", time.textFont == "HelveticaNeue-Light" and time.textSize == 22 and time.textColor.hex == "#D6D6D6")
local button = stopElements(c)
check("a Stop button", #button == 2 and button[2].text == "Stop" and button[1].fillColor.hex == "#2A2A2A")
check("button size", button[1].frame.w == 52 and button[1].frame.h == 24 and button[1].roundedRectRadii.xRadius == 6)
check("button at the right", button[1].frame.x + button[1].frame.w == c.rect.w - 8)
check("button tracks mouse-up", button[1].trackMouseUp == true and button[2].trackMouseUp == true)

-- The elapsed time, redrawn every 0.25 s.
check("starts at 0:00", time.text == "0:00" and timer.text() == "0:00")
check("redraws every 0.25 s", #timers == 1 and timers[1].interval == 0.25)
clock = 65 * 1e9
tick()
check("1:05 after 65 s", time.text == "1:05" and timer.text() == "1:05")
clock = 65.9 * 1e9
tick()
check("whole seconds only", timer.text() == "1:05")
check("a second show changes nothing", timer.show(function() error("not this one") end) == true and #canvases == 1)

-- Stop calls back once; other clicks are ignored.
c.mouse(c, "mouseDown", "stop", 10, 10)
check("mouse-down does nothing", stops == 0)
c.mouse(c, "mouseUp", "time", 10, 10)
check("mouse-up elsewhere does nothing", stops == 0)
c.mouse(c, "mouseUp", "stop", 10, 10)
c.mouse(c, "mouseUp", "stop", 10, 10)
check("Stop calls back once", stops == 1)

-- Hide deletes the canvas and stops the redraw.
timer.hide()
check("canvas deleted", c.deleted)
check("redraw stopped", timers[1].stopped)
check("not showing", timer.isShowing() == false and timer.text() == nil)
timer.hide()
check("hide twice is fine", true)

-- Shown again: counts from 0:00 and Stop works again.
clock = 200 * 1e9
check("shows again", timer.show(function() stops = stops + 1 end) == true)
check("a new canvas", #canvases == 2 and canvases[2] ~= c)
check("from 0:00 again", timer.text() == "0:00")
clock = 203 * 1e9
tick()
check("3 s later", timer.text() == "0:03")
canvases[2].mouse(canvases[2], "mouseUp", "stop")
check("Stop works again", stops == 2)
timer.hide()

-- A callback that fails is logged, not raised.
timer.show(function() error("boom") end)
canvases[3].mouse(canvases[3], "mouseUp", "stop")
check("failing callback logged", printed[#printed]:find("boom", 1, true) ~= nil)
timer.hide()

-- hs.canvas throwing never raises.
canvasThrows = true
local other = newTimer()
local ok, result = pcall(other.show, function() end)
check("no error when hs.canvas throws", ok and result == false and other.isShowing() == false)
check("logged", printed[#printed]:find("could not be drawn", 1, true) ~= nil)
check("hide after a failed show", pcall(other.hide))
canvasThrows = false

-- A canvas that will not show is cleaned up.
hs.canvas.new = function(rect)
  local broken = fakeCanvas(rect)
  function broken:show() error("no window server") end
  canvases[#canvases + 1] = broken
  return broken
end
local third = newTimer()
check("show fails cleanly", third.show(function() end) == false and canvases[#canvases].deleted)

io.write(("record_timer.lua: %d passed\n"):format(passed))
