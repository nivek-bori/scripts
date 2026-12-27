-- Tests trigger/grace_countdown.lua with a fake canvas, screen, mouse, timers and settings. Run from the repository root.
local S = 1000000000
local KEY = "focus.countdownPosition.v1"
local FLOATING = 3

local function check(condition, message)
  if not condition then error(message or "check failed", 2) end
end

-- A fresh fake hs and countdown. o.failCanvas: "raise" or "nil"; o.failSet: settings.set raises;
-- o.noSettings: the factory gets no settings (hs.settings is used); o.noLightFont: HelveticaNeue-Light is missing.
local function setup(o)
  o = o or {}
  local F = { now = 0, canvases = {}, timers = {}, store = {}, sets = 0, pointer = { x = 0, y = 0 }, left = false, printed = {},
    validFontName = o.noLightFont and "" or "HelveticaNeue-Light" }

  local function timer(kind, interval, fn)
    local t = { kind = kind, interval = interval, fn = fn, running = true }
    function t:stop() self.running = false; return self end
    F.timers[#F.timers + 1] = t
    return t
  end

  local function newCanvas(frame)
    if o.failCanvas == "raise" then error("no canvas today") end
    if o.failCanvas == "nil" then return nil end
    local c = { frame = { x = frame.x, y = frame.y, w = frame.w, h = frame.h }, elements = {}, showing = false, deleted = false }
    function c:appendElements(...) for _, e in ipairs({ ... }) do self.elements[#self.elements + 1] = e end; return self end
    function c:elementAttribute(index, key, value) self.elements[index][key] = value; return self end
    function c:level(v) self.levelValue = v; return self end
    function c:behavior(v) self.behaviorValue = v; return self end
    function c:clickActivating(v) self.clickActivatingValue = v; return self end
    function c:canvasMouseEvents(down, up) self.mouseDown, self.mouseUp = down, up; return self end
    function c:mouseCallback(fn) self.callback = fn; return self end
    function c:show() self.showing = true; return self end
    function c:delete() self.deleted = true; self.showing = false end
    function c:topLeft(point)
      if point == nil then return { x = self.frame.x, y = self.frame.y } end
      self.frame.x, self.frame.y = point.x, point.y
      return self
    end
    F.canvases[#F.canvases + 1] = c
    return c
  end

  local function screen(frame, full)
    return { frame = function() return frame end, fullFrame = function() return full end }
  end
  local main = screen({ x = 0, y = 25, w = 1440, h = 875 }, { x = 0, y = 0, w = 1440, h = 900 })
  local side = screen({ x = 1440, y = 0, w = 1920, h = 1080 }, { x = 1440, y = 0, w = 1920, h = 1080 })

  local settings = {
    get = function(key) return F.store[key] end,
    set = function(key, value)
      if o.failSet then error("settings unavailable") end
      F.sets = F.sets + 1
      F.store[key] = value
    end,
  }

  local hs = {
    canvas = { new = newCanvas, windowLevels = { floating = FLOATING } },
    timer = {
      absoluteTime = function() return F.now end,
      doEvery = function(interval, fn) return timer("every", interval, fn) end,
      doAfter = function(delay, fn) return timer("after", delay, fn) end,
    },
    screen = { mainScreen = function() return main end, allScreens = function() return { main, side } end },
    mouse = {
      absolutePosition = function() return { x = F.pointer.x, y = F.pointer.y } end,
      getButtons = function() return { left = F.left } end,
    },
    styledtext = {
      validFont = function(name) return name == F.validFontName end,
      defaultFonts = { system = { name = ".AppleSystemUIFont" } },
    },
    drawing = {
      getTextDrawingSize = function(text, style)
        F.measured = { text = text, font = style.font, size = style.size }
        return { w = 49.3 * style.size / 26, h = 31.2 * style.size / 26 }
      end,
    },
    settings = o.noSettings and settings or nil,
  }
  setmetatable(hs, { __index = function(_, key) error("the countdown used hs." .. key, 2) end })

  local env = setmetatable({
    hs = hs,
    print = function(...) F.printed[#F.printed + 1] = table.concat({ ... }, " ") end,
  }, { __index = _G })
  local factory = assert(loadfile("trigger/grace_countdown.lua", "t", env))()
  F.countdown = factory(not o.noSettings and settings or nil)
  return F
end

local function running(F, interval)
  local list = {}
  for _, t in ipairs(F.timers) do
    if t.running and (interval == nil or t.interval == interval) then list[#list + 1] = t end
  end
  return list
end
local function fire(F, interval)                     -- one firing of every running timer with this interval
  for _, t in ipairs(running(F, interval)) do
    if t.running then
      if t.kind == "after" then t.running = false end
      t.fn()
    end
  end
end
local function at(F, seconds) F.now = math.floor(seconds * S); fire(F, 0.25) end
local function liveCanvases(F)
  local n = 0
  for _, c in ipairs(F.canvases) do if c.showing and not c.deleted then n = n + 1 end end
  return n
end

local tests = {}
local function test(name, fn) tests[#tests + 1] = { name = name, fn = fn } end

test("update creates one window with exactly two elements at the default top-right position", function()
  local F = setup()
  local cd = F.countdown
  check(cd.isShowing() == false and cd.text() == nil, "nothing before the first update")
  cd.update(600 * S, true)
  check(#F.canvases == 1 and liveCanvases(F) == 1, "one window")
  local c = F.canvases[1]
  check(#c.elements == 2, "exactly two elements, got " .. #c.elements)
  local box, text = c.elements[1], c.elements[2]
  check(box.type == "rectangle" and box.action == "strokeAndFill", "a filled, stroked rectangle")
  check(box.fillColor.hex == "#0A0A0A" and box.strokeWidth == 2 and box.strokeColor.hex == "#3D3D3D", "the dark fill and soft border")
  check(box.roundedRectRadii.xRadius == 16 and box.roundedRectRadii.yRadius == 16, "rounded corners")
  check(box.frame.x == 1 and box.frame.w == c.frame.w - 2, "the border stays inside the window")
  check(text.type == "text" and text.textFont == "HelveticaNeue-Light" and text.textSize == 52, "light digits at 52 pt")
  check(text.textColor.hex == "#D6D6D6" and text.textAlignment == "center", "light grey, centred")
  check(F.measured.text == "10:00" and F.measured.font == "HelveticaNeue-Light" and F.measured.size == 52, "sized from 10:00")
  -- 98.6 × 62.4 rounds up to 99 × 63; plus 16 and 6 padding on each side
  check(c.frame.w == 131 and c.frame.h == 75, string.format("size 131 × 75, got %s × %s", c.frame.w, c.frame.h))
  check(text.frame.y == 6 and text.frame.h == 63 and text.frame.x == 0 and text.frame.w == 131, "the text is centred in the window")
  check(c.frame.x == 1440 - 12 - 131 and c.frame.y == 25 + 12, string.format("top right of the visible frame, got %s, %s", c.frame.x, c.frame.y))
  check(c.levelValue == FLOATING, "floating level")
  check(table.concat(c.behaviorValue, ",") == "canJoinAllSpaces,fullScreenAuxiliary,ignoresCycle", "window behaviour")
  check(c.clickActivatingValue == false, "clicking does not take focus")
  check(c.mouseDown == true and c.mouseUp == true and type(c.callback) == "function", "mouse events for dragging")
  check(cd.isShowing() == true and cd.text() == "10:00" and text.text == "10:00", "shows 10:00")
end)

test("the text: 5:00, 4:59, 0:01 and 0:00", function()
  local F = setup()
  local cd = F.countdown
  local cases = {
    { 300 * S, "5:00" }, { 298.2 * S, "4:59" }, { 299.2 * S, "5:00" }, { 299 * S, "4:59" }, { 61 * S, "1:01" },
    { 0.4 * S, "0:01" }, { 0, "0:00" }, { -5 * S, "0:00" }, { 0 / 0, "0:00" },
  }
  for _, case in ipairs(cases) do
    cd.update(case[1], false)
    check(cd.text() == case[2], string.format("%s ns shows %s, got %s", tostring(case[1]), case[2], tostring(cd.text())))
    check(F.canvases[1].elements[2].text == case[2], "the canvas shows it too")
  end
  check(#F.canvases == 1, "one window throughout")
  local font = setup({ noLightFont = true })
  font.countdown.update(300 * S, true)
  check(font.canvases[1].elements[2].textFont == ".AppleSystemUIFont", "without HelveticaNeue-Light, the system font")
  check(font.measured.font == ".AppleSystemUIFont", "measured in the font it draws with")
end)

test("a running update ticks down by itself and stops at 0:00; a held one does not tick", function()
  local F = setup()
  local cd = F.countdown
  F.now = 10 * S
  cd.update(3 * S, true)
  check(#running(F, 0.25) == 1, "a 0.25 s timer")
  at(F, 10.5); check(cd.text() == "0:03", "0:03 after 0.5 s, got " .. cd.text())
  at(F, 11.2); check(cd.text() == "0:02", "0:02 after 1.2 s, got " .. cd.text())
  at(F, 12.9); check(cd.text() == "0:01", "0:01 after 2.9 s, got " .. cd.text())
  at(F, 13); check(cd.text() == "0:00", "0:00 at 3 s, got " .. cd.text())
  check(#running(F, 0.25) == 0, "the timer stops at 0:00")
  F.now = 20 * S
  check(cd.text() == "0:00" and cd.isShowing(), "still shows 0:00")

  cd.update(100 * S, true)
  cd.update(90 * S, true)
  check(#running(F, 0.25) == 1, "updates reuse one timer")
  at(F, 21.5); check(cd.text() == "1:29", "counts from the latest update, got " .. cd.text())

  cd.update(120 * S, false)
  check(#running(F, 0.25) == 0, "a held update stops the timer")
  F.now = 40 * S
  fire(F, 0.25)
  check(cd.text() == "2:00", "a held update does not tick")
end)

test("a second update reuses the window and does not move it", function()
  local F = setup()
  local cd = F.countdown
  cd.update(300 * S, true)
  local c = F.canvases[1]
  c:topLeft({ x = 500, y = 600 })                       -- where the user put it
  cd.update(250 * S, true)
  cd.update(240 * S, false)
  check(#F.canvases == 1, "the same window")
  check(c.frame.x == 500 and c.frame.y == 600, "not moved")
  check(cd.text() == "4:00", "shows the new time")
end)

test("hide removes the window and stops the timer; hiding twice is safe", function()
  local F = setup()
  local cd = F.countdown
  cd.hide()
  cd.update(300 * S, true)
  cd.hide()
  check(F.canvases[1].deleted, "the window is removed")
  check(#running(F) == 0, "no timer runs")
  check(cd.isShowing() == false and cd.text() == nil, "nothing showing")
  cd.hide()
  cd.update(100 * S, false)
  check(#F.canvases == 2 and liveCanvases(F) == 1 and cd.text() == "1:40", "a later update makes a new window")
end)

test("dragging moves the window with the pointer, ends on release and saves where it was left", function()
  local F = setup()
  local cd = F.countdown
  cd.update(300 * S, true)
  local c = F.canvases[1]
  F.pointer, F.left = { x = c.frame.x + 12, y = c.frame.y + 8 }, true
  c.callback(c, "mouseDown", "_canvas_", 12, 8)
  check(#running(F, 1 / 60) == 1, "a 1/60 s drag timer")
  F.pointer = { x = 1000, y = 300 }
  fire(F, 1 / 60)
  check(c.frame.x == 988 and c.frame.y == 292, string.format("follows the pointer, got %s, %s", c.frame.x, c.frame.y))
  cd.update(290 * S, true)
  check(c.frame.x == 988 and c.frame.y == 292, "an update does not move a window being dragged")
  F.pointer = { x = 900, y = 200 }
  fire(F, 1 / 60)
  check(c.frame.x == 888 and c.frame.y == 192, "keeps following")
  check(F.store[KEY] == nil, "nothing saved mid-drag")
  F.left = false
  fire(F, 1 / 60)
  check(#running(F, 1 / 60) == 0, "the drag ends when the button is released")
  local saved = F.store[KEY]
  check(saved and saved.x == 888 and saved.y == 192, "the position is saved")
  F.pointer = { x = 100, y = 100 }
  fire(F, 1 / 60)
  check(c.frame.x == 888, "no longer follows")
  c.callback(c, "mouseUp", "_canvas_", 0, 0)
  check(#running(F, 1 / 60) == 0, "mouseUp starts nothing")
end)

test("a click without movement saves nothing", function()
  local F = setup()
  local cd = F.countdown
  cd.update(300 * S, true)
  local c = F.canvases[1]
  local x, y = c.frame.x, c.frame.y
  F.pointer, F.left = { x = x + 5, y = y + 5 }, true
  c.callback(c, "mouseDown", "_canvas_", 5, 5)
  fire(F, 1 / 60)
  F.left = false
  fire(F, 1 / 60)
  check(F.sets == 0 and F.store[KEY] == nil, "nothing saved")
  check(c.frame.x == x and c.frame.y == y, "not moved")
  check(#running(F, 1 / 60) == 0, "the drag timer stopped")
end)

test("a saved position is used on the next show; one off every screen falls back to the default", function()
  local F = setup()
  local cd = F.countdown
  F.store[KEY] = { x = 888, y = 192 }
  cd.update(300 * S, true)
  check(F.canvases[1].frame.x == 888 and F.canvases[1].frame.y == 192, "the saved position")
  cd.hide()
  F.store[KEY] = { x = 2000, y = 500 }                 -- on the second screen
  cd.update(300 * S, true)
  check(F.canvases[2].frame.x == 2000, "a position on another screen is used")
  for _, bad in ipairs({ { x = 5000, y = 5000 }, { x = -500, y = 10 }, { x = "1", y = 2 }, "here", 7 }) do
    cd.hide()
    F.store[KEY] = bad
    cd.update(300 * S, true)
    local c = F.canvases[#F.canvases]
    check(c.frame.x == 1440 - 12 - c.frame.w and c.frame.y == 37, "falls back to the default for " .. tostring(bad))
  end
end)

test("a drag the settings cannot save still keeps its place for the next show", function()
  local F = setup({ failSet = true })
  local cd = F.countdown
  cd.update(300 * S, true)
  local c = F.canvases[1]
  F.pointer, F.left = { x = c.frame.x, y = c.frame.y }, true
  c.callback(c, "mouseDown", "_canvas_", 0, 0)
  F.pointer = { x = 400, y = 400 }
  fire(F, 1 / 60)
  F.left = false
  fire(F, 1 / 60)                                        -- the save raises inside; nothing escapes
  cd.hide()
  cd.update(200 * S, true)
  check(F.canvases[2].frame.x == 400 and F.canvases[2].frame.y == 400, "remembered without settings")
end)

test("without settings passed, hs.settings is used", function()
  local F = setup({ noSettings = true })
  F.store[KEY] = { x = 300, y = 300 }
  F.countdown.update(300 * S, true)
  check(F.canvases[1].frame.x == 300, "read from hs.settings")
end)

test("preview shows for 8 s and removes itself, ignores hide, is not isShowing, and a real update replaces it", function()
  local F = setup()
  local cd = F.countdown
  check(cd.preview(200 * S) == true, "preview returns true")
  check(liveCanvases(F) == 1 and cd.text() == "3:20", "shows the time given")
  check(cd.isShowing() == false, "isShowing is false during a preview")
  local afters = running(F, 8)
  check(#afters == 1 and afters[1].kind == "after", "an 8 s timer")
  at(F, 2.5); check(cd.text() == "3:18", "it counts down, got " .. cd.text())
  cd.hide()
  check(liveCanvases(F) == 1, "hide is ignored during a preview")
  fire(F, 8)
  check(F.canvases[1].deleted and cd.text() == nil, "removed after 8 s")
  check(#running(F) == 0, "no timer left")

  check(cd.preview() == true and cd.text() == "10:00", "defaults to 10 minutes")
  cd.update(120 * S, true)
  check(cd.isShowing() == true and #F.canvases == 2 and cd.text() == "2:00", "a real update takes over the window")
  check(#running(F, 8) == 0, "the preview's timer is stopped")
  cd.hide()
  check(F.canvases[2].deleted, "hide works again after the preview ended")
end)

test("stop removes the window and ends every timer, drag and preview", function()
  local F = setup()
  local cd = F.countdown
  cd.preview(300 * S)
  local c = F.canvases[1]
  F.left = true
  c.callback(c, "mouseDown", "_canvas_", 0, 0)
  check(#running(F) == 3, "count, preview and drag timers run")
  cd.stop()
  check(c.deleted and #running(F) == 0, "all gone")
  check(cd.isShowing() == false and cd.text() == nil, "nothing showing")
  cd.stop()
  cd.update(10 * S, true)
  cd.stop()
  check(#running(F) == 0 and liveCanvases(F) == 0, "stop after a real update too")
end)

test("a canvas that cannot be created makes update do nothing without raising", function()
  for _, mode in ipairs({ "raise", "nil" }) do
    local F = setup({ failCanvas = mode })
    local cd = F.countdown
    cd.update(300 * S, true)
    cd.update(200 * S, false)
    check(cd.isShowing() == false and cd.text() == nil, mode .. ": nothing showing")
    check(#running(F) == 0, mode .. ": no timer")
    cd.hide()
    check(cd.preview(100 * S) == true and #running(F) == 0, mode .. ": preview still answers, starts nothing")
    cd.stop()
    check(#F.printed >= 1 and F.printed[1]:find("[focus]", 1, true), mode .. ": the failure is printed")
  end
end)

test("no hs.eventtap and no webview", function()
  local file = assert(io.open("trigger/grace_countdown.lua", "r"))
  local source = file:read("a")
  file:close()
  check(not source:find("eventtap", 1, true) and not source:find("webview", 1, true), "the source mentions neither")
  check(source:match("^%-%- ") ~= nil, "starts with a comment")
  -- the fake hs raises on any unknown member, so every test above also proved no hs.eventtap was reached
end)

for _, t in ipairs(tests) do
  local ok, err = pcall(t.fn)
  if not ok then error(t.name .. ": " .. tostring(err), 0) end
end

print("PASS trigger/tests/grace_countdown.lua")
