-- The record timer: a small dark window, top right, showing how long the screen has been recording, with Stop.
-- The view shows it while the proof window steps aside for a screen recording; Stop calls back once.

-- The look, after the grace countdown (../trigger/grace_countdown.lua). Tune here.
local BACKGROUND <const> = { hex = "#0A0A0A", alpha = 1 }
local BORDER_COLOR <const> = { hex = "#3D3D3D", alpha = 1 }
local BORDER_WIDTH <const> = 1
local CORNER_RADIUS <const> = 8
local DOT_COLOR <const> = { hex = "#FF453A", alpha = 1 }
local DOT_SIZE <const> = 8
local FONT_NAME <const> = "HelveticaNeue-Light"                  -- light, and its digits are all one width
local DIGITS_SIZE <const> = 22
local DIGITS_COLOR <const> = { hex = "#D6D6D6", alpha = 1 }
local BUTTON_FILL <const> = { hex = "#2A2A2A", alpha = 1 }
local BUTTON_TEXT <const> = { hex = "#E8E8E8", alpha = 1 }
local BUTTON_W <const>, BUTTON_H <const>, BUTTON_RADIUS <const> = 52, 24, 6
local BUTTON_TEXT_SIZE <const> = 13
local PADDING <const> = 8
local HEIGHT <const> = 38
local MARGIN <const> = 12                                        -- from the screen frame's top and right edges
local TICK_SECONDS <const> = 0.25

local function label(ns)                                         -- 65 s → "1:05"
  local seconds = math.floor((tonumber(ns) or 0) / 1e9)
  if not (seconds > 0) then seconds = 0 end                      -- also NaN
  seconds = math.min(seconds, 99 * 60 + 59)
  return string.format("%d:%02d", seconds // 60, seconds % 60)
end

local function call(object, method, ...)                         -- a method call that may fail
  if not object then return false end
  return pcall(object[method], object, ...)
end

return function()
  local timer = {}
  local canvas, shown, since, ticker, onStop
  local stopped = false                                          -- Stop was pressed since it was shown

  local function now() return hs.timer.absoluteTime() end

  local function fontName()
    local ok, valid = pcall(hs.styledtext.validFont, FONT_NAME)
    if ok and valid then return FONT_NAME end
    local found, name = pcall(function() return hs.styledtext.defaultFonts.system.name end)
    return found and name or nil
  end

  local function textSize(font)                                  -- room for "00:00", rounded up
    local ok, box = pcall(hs.drawing.getTextDrawingSize, "00:00", { font = font, size = DIGITS_SIZE })
    local w, h = DIGITS_SIZE * 2.5, DIGITS_SIZE * 1.25            -- a fair guess if it cannot be measured
    if ok and type(box) == "table" and tonumber(box.w) and tonumber(box.h) then w, h = box.w, box.h end
    return math.ceil(w), math.ceil(h)
  end

  local function pressStop()
    if stopped or not canvas then return end
    stopped = true
    if onStop then
      local ok, err = pcall(onStop)
      if not ok then print("[focus] record timer stop: " .. tostring(err)) end
    end
  end

  local function create()
    local font = fontName()
    local textW, textH = textSize(font)
    local w = PADDING + DOT_SIZE + PADDING + textW + PADDING + BUTTON_W + PADDING
    local f = (hs.screen.mainScreen() or hs.screen.primaryScreen()):frame()   -- excludes the menu bar and Dock
    local c = hs.canvas.new({ x = f.x + f.w - MARGIN - w, y = f.y + MARGIN, w = w, h = HEIGHT })
    if not c then return nil end
    local inset = BORDER_WIDTH / 2                               -- keep the whole stroke inside the window
    local buttonX, buttonY = w - PADDING - BUTTON_W, (HEIGHT - BUTTON_H) / 2
    local buttonTextH = math.ceil(BUTTON_TEXT_SIZE * 1.25)
    c:appendElements({
      type = "rectangle", action = "strokeAndFill",
      fillColor = BACKGROUND, strokeColor = BORDER_COLOR, strokeWidth = BORDER_WIDTH,
      roundedRectRadii = { xRadius = CORNER_RADIUS, yRadius = CORNER_RADIUS },
      frame = { x = inset, y = inset, w = w - 2 * inset, h = HEIGHT - 2 * inset },
    }, {
      type = "circle", action = "fill", fillColor = DOT_COLOR,
      center = { x = PADDING + DOT_SIZE / 2, y = HEIGHT / 2 }, radius = DOT_SIZE / 2,
    }, {
      id = "time", type = "text", text = label(0), textFont = font, textSize = DIGITS_SIZE,
      textColor = DIGITS_COLOR, textAlignment = "center",
      frame = { x = PADDING + DOT_SIZE + PADDING, y = (HEIGHT - textH) / 2, w = textW, h = textH },
    }, {
      id = "stop", type = "rectangle", action = "fill", fillColor = BUTTON_FILL, trackMouseUp = true,
      roundedRectRadii = { xRadius = BUTTON_RADIUS, yRadius = BUTTON_RADIUS },
      frame = { x = buttonX, y = buttonY, w = BUTTON_W, h = BUTTON_H },
    }, {
      id = "stop", type = "text", text = "Stop", textSize = BUTTON_TEXT_SIZE, textColor = BUTTON_TEXT,
      textAlignment = "center", trackMouseUp = true,
      frame = { x = buttonX, y = buttonY + (BUTTON_H - buttonTextH) / 2, w = BUTTON_W, h = buttonTextH },
    })
    c:level(hs.canvas.windowLevels.status)
    c:behavior({ "canJoinAllSpaces", "fullScreenAuxiliary" })
    c:clickActivating(false)
    c:mouseCallback(function(_, message, id)
      if message == "mouseUp" and id == "stop" then pressStop() end
    end)
    return c
  end

  local function draw()
    if not canvas or not since then return end
    local text = label(now() - since)
    if text == shown then return end
    if call(canvas, "elementAttribute", 3, "text", text) then shown = text end
  end

  local function remove()                                        -- the window and its redraw timer
    if ticker then call(ticker, "stop") end
    if canvas then call(canvas, "delete") end
    canvas, shown, since, ticker, onStop = nil, nil, nil, nil, nil
  end

  -- Shows the timer from 0:00. Returns true when it is on screen. Showing it again while it shows changes nothing.
  function timer.show(callback)
    if canvas then return true end
    local ok, c = pcall(create)
    if not ok or not c then
      print("[focus] record timer could not be drawn: " .. tostring(ok and "no canvas" or c))
      return false
    end
    canvas, shown, onStop, stopped = c, label(0), callback, false
    local started, at = pcall(now)
    since = started and at or 0
    if not call(canvas, "show") then remove(); return false end
    local fine, t = pcall(hs.timer.doEvery, TICK_SECONDS, function()
      local drawn, err = pcall(draw)
      if not drawn then print("[focus] record timer: " .. tostring(err)) end
    end)
    if fine then ticker = t end
    return true
  end

  function timer.hide() remove() end

  function timer.isShowing() return canvas ~= nil end

  function timer.text() return canvas and shown or nil end      -- what it shows now, for tests

  return timer
end
