-- The grace countdown: a small dark window, top right, showing only the time left of the allowance.
-- The engine tells it what to show; it decides nothing. It can be dragged anywhere and stays there.

-- The look. Tune here.
local BACKGROUND <const> = { hex = "#0A0A0A", alpha = 1 }        -- near-black, as in the reference
local BORDER_COLOR <const> = { hex = "#3D3D3D", alpha = 1 }      -- thin and soft; opaque, so it reads the same on any page
local BORDER_WIDTH <const> = 2
local CORNER_RADIUS <const> = 16
local FONT_NAME <const> = "HelveticaNeue-Light"                  -- light, and its digits are all one width
local DIGITS_SIZE <const> = 52
local DIGITS_COLOR <const> = { hex = "#D6D6D6" }                 -- light grey, not pure white
local PADDING_X <const>, PADDING_Y <const> = 16, 6
local MARGIN <const> = 12                                        -- from the screen's top-right corner

local POSITION_KEY <const> = "focus.countdownPosition.v1"
local TICK_SECONDS <const> = 0.25
local DRAG_SECONDS <const> = 1 / 60
local PREVIEW_SECONDS <const> = 8
local FULL_NS <const> = 10 * 60 * 1000000000

local function label(ns)                                         -- 600 s → "10:00"; anything at or below 0 → "0:00"
  local seconds = math.ceil((tonumber(ns) or 0) / 1e9)
  if not (seconds > 0) then seconds = 0 end                      -- also NaN
  seconds = math.floor(math.min(seconds, 99 * 60 + 59))
  return string.format("%d:%02d", seconds // 60, seconds % 60)
end

local function call(object, method, ...)                         -- a method call that may fail
  if not object then return false end
  return pcall(object[method], object, ...)
end

return function(settings)
  settings = settings or hs.settings
  local countdown = {}
  local canvas, shown                  -- the window, and the text on it
  local baseNs, since, ticker          -- while counting: time left at `since`, and the timer that redraws
  local previewing, previewTimer
  local drag                           -- { timer, dx, dy, moved } while the pointer holds the window
  local placed                         -- where it was last dragged to, in case saving that failed

  local function now() return hs.timer.absoluteTime() end
  local function stopTimer(timer) if timer then call(timer, "stop") end end

  local function fontName()
    local ok, valid = pcall(hs.styledtext.validFont, FONT_NAME)
    if ok and valid then return FONT_NAME end
    local found, name = pcall(function() return hs.styledtext.defaultFonts.system.name end)
    return found and name or nil
  end

  local function measure(font)                                   -- fit the full allowance without resizing while counting
    local ok, box = pcall(hs.drawing.getTextDrawingSize, label(FULL_NS), { font = font, size = DIGITS_SIZE })
    local w, h = DIGITS_SIZE * 2.8, DIGITS_SIZE * 1.25            -- a fair guess if it cannot be measured
    if ok and type(box) == "table" and tonumber(box.w) and tonumber(box.h) then w, h = box.w, box.h end
    return math.ceil(w), math.ceil(h)
  end

  local function onSomeScreen(point, w, h)                       -- is the window's centre on a screen?
    if type(point) ~= "table" or type(point.x) ~= "number" or type(point.y) ~= "number" then return false end
    local cx, cy = point.x + w / 2, point.y + h / 2
    local ok, screens = pcall(hs.screen.allScreens)
    if not ok or type(screens) ~= "table" then return false end
    for _, screen in ipairs(screens) do
      local got, f = call(screen, "fullFrame")
      if got and type(f) == "table" and cx >= f.x and cx < f.x + f.w and cy >= f.y and cy < f.y + f.h then return true end
    end
    return false
  end

  local function position(w, h)
    local ok, saved = pcall(settings.get, POSITION_KEY)
    if ok and onSomeScreen(saved, w, h) then return { x = saved.x, y = saved.y } end
    if onSomeScreen(placed, w, h) then return { x = placed.x, y = placed.y } end
    local f = hs.screen.mainScreen():frame()                     -- excludes the menu bar and Dock
    return { x = f.x + f.w - MARGIN - w, y = f.y + MARGIN }
  end

  local function endDrag()
    if not drag then return end
    stopTimer(drag.timer)
    local moved = drag.moved
    drag = nil
    if not moved or not canvas then return end
    local ok, at = call(canvas, "topLeft")
    if ok and type(at) == "table" then
      placed = { x = at.x, y = at.y }
      pcall(settings.set, POSITION_KEY, { x = at.x, y = at.y })
    end
  end

  local function follow()                                        -- one drag step: move with the pointer
    if not drag or not canvas then return endDrag() end
    local okButtons, buttons = pcall(hs.mouse.getButtons)
    if not okButtons or type(buttons) ~= "table" or not buttons.left then return endDrag() end
    local okPointer, pointer = pcall(hs.mouse.absolutePosition)
    if not okPointer or type(pointer) ~= "table" then return end
    local to = { x = pointer.x - drag.dx, y = pointer.y - drag.dy }
    local okAt, at = call(canvas, "topLeft")
    if okAt and type(at) == "table" and at.x == to.x and at.y == to.y then return end
    drag.moved = true
    call(canvas, "topLeft", to)
  end

  local function onMouse(_, message)
    if message ~= "mouseDown" or drag or not canvas then return end
    local okPointer, pointer = pcall(hs.mouse.absolutePosition)
    local okAt, at = call(canvas, "topLeft")
    if not okPointer or not okAt or type(pointer) ~= "table" or type(at) ~= "table" then return end
    drag = { dx = pointer.x - at.x, dy = pointer.y - at.y, moved = false }
    local ok, timer = pcall(hs.timer.doEvery, DRAG_SECONDS, function()
      local fine, err = pcall(follow)
      if not fine then print("[focus] countdown drag: " .. tostring(err)); endDrag() end
    end)
    if ok then drag.timer = timer else drag = nil end
  end

  local function create()
    local font = fontName()
    local textW, textH = measure(font)
    local w, h = textW + 2 * PADDING_X, textH + 2 * PADDING_Y
    local at = position(w, h)
    local c = hs.canvas.new({ x = at.x, y = at.y, w = w, h = h })
    if not c then return nil end
    local inset = BORDER_WIDTH / 2                               -- keep the whole stroke inside the window
    c:appendElements({
      type = "rectangle", action = "strokeAndFill",
      fillColor = BACKGROUND, strokeColor = BORDER_COLOR, strokeWidth = BORDER_WIDTH,
      roundedRectRadii = { xRadius = CORNER_RADIUS, yRadius = CORNER_RADIUS },
      frame = { x = inset, y = inset, w = w - 2 * inset, h = h - 2 * inset },
    }, {
      type = "text", text = label(FULL_NS), textFont = font, textSize = DIGITS_SIZE,
      textColor = DIGITS_COLOR, textAlignment = "center",
      frame = { x = 0, y = PADDING_Y, w = w, h = textH },
    })
    c:level(hs.canvas.windowLevels.floating)
    c:behavior({ "canJoinAllSpaces", "fullScreenAuxiliary", "ignoresCycle" })
    c:clickActivating(false)
    c:canvasMouseEvents(true, true)
    c:mouseCallback(onMouse)
    return c
  end

  local function draw(ns)
    local text = label(ns)
    if text == shown then return end
    if call(canvas, "elementAttribute", 2, "text", text) then shown = text end
  end

  local function remove()                                        -- the window and every timer
    stopTimer(ticker); ticker = nil
    stopTimer(previewTimer); previewTimer = nil
    previewing = false
    endDrag()
    if canvas then call(canvas, "delete") end
    canvas, shown, baseNs, since = nil, nil, nil, nil
  end

  local function left() return baseNs - (now() - since) end

  local function tick()
    if not canvas or not baseNs then stopTimer(ticker); ticker = nil; return end
    local ns = left()
    draw(ns)
    if ns <= 0 then stopTimer(ticker); ticker = nil end          -- holds at 0:00
  end

  -- Shows `ns` and, if `running`, counts down from it. Returns true when it is on screen.
  local function show(ns, running)
    if not canvas then
      local ok, c = pcall(create)
      if not ok or not c then
        print("[focus] countdown could not be drawn: " .. tostring(ok and "no canvas" or c))
        return false
      end
      canvas, shown = c, label(FULL_NS)
      if not call(canvas, "show") then remove(); return false end
    end
    baseNs, since = tonumber(ns) or 0, now()
    draw(baseNs)
    if running and baseNs > 0 then
      if not ticker then
        local ok, timer = pcall(hs.timer.doEvery, TICK_SECONDS, function()
          local fine, err = pcall(tick)
          if not fine then print("[focus] countdown: " .. tostring(err)) end
        end)
        if ok then ticker = timer end
      end
    else
      stopTimer(ticker); ticker = nil
    end
    return true
  end

  function countdown.update(remainingNs, running)
    if previewing then                                           -- a real update ends a preview, keeping the window
      stopTimer(previewTimer); previewTimer = nil
      previewing = false
    end
    show(remainingNs, running == true)
  end

  function countdown.hide()
    if previewing then return end
    remove()
  end

  function countdown.isShowing() return canvas ~= nil and not previewing end

  function countdown.text() return canvas and shown or nil end

  function countdown.preview(remainingNs)
    stopTimer(previewTimer); previewTimer = nil
    previewing = true
    if not show(remainingNs or FULL_NS, true) then previewing = false; return true end
    local ok, timer = pcall(hs.timer.doAfter, PREVIEW_SECONDS, function()
      previewTimer = nil
      if previewing then remove() end
    end)
    if ok then previewTimer = timer else remove() end
    return true
  end

  function countdown.stop() remove() end

  return countdown
end
