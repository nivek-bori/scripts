-- Lock the keyboard and mouse for 90 seconds and show other things to do.
local LOCK_SECONDS = 90

local activities = {
  { label = "Ultrarest meditation", bullet = "#AEE1C8" },
  { label = "Light physical activity", bullet = "#A9CEEF" },
  { label = "Create", bullet = "#EAC892" },
  { label = "Art", bullet = "#DEAFCF" },
  { label = "Read", bullet = "#C1C7EE" },
}

local panelColors = { { hex = "#202A2C", alpha = 0.79 }, { hex = "#1A1C27", alpha = 0.79 } }
local pillColors = { { hex = "#263737", alpha = 0.76 }, { hex = "#1D2730", alpha = 0.76 } }
local border = { hex = "#657476", alpha = 0.62 }
local titleColor = { hex = "#EFF3F1" }
local accent = { hex = "#C5E7D8" }

local function now()
  return hs.timer.absoluteTime() / 1e9
end

local function textElement(id, text, frame, size, color)
  return {
    id = id, type = "text", text = text, frame = frame,
    textSize = size, textColor = color,
  }
end

local function box(width, height, radius, colors)
  return {
    type = "rectangle", action = "strokeAndFill",
    fillGradient = "linear", fillGradientColors = colors, fillGradientAngle = 330,
    strokeColor = border, strokeWidth = 1,
    frame = { x = 0.5, y = 0.5, w = width - 1, h = height - 1 },
    roundedRectRadii = { xRadius = radius, yRadius = radius },
  }
end

local function style(canvas)
  return canvas:level(hs.canvas.windowLevels.overlay)
    :behavior({ "canJoinAllSpaces", "fullScreenAuxiliary", "ignoresCycle" })
    :clickActivating(false)
end

local function setCountdown(session, seconds)
  if seconds == session.seconds then return end
  local time = string.format("%d:%02d", seconds // 60, seconds % 60)
  session.pill.countdown.text = session.preview and ("Preview · " .. time) or (time .. " left")
  session.seconds = seconds
end

local function showOverlays(session, desktop, duration)
  local panelWidth = math.min(432, desktop.w - 32)
  local rowHeight = math.min(55, math.floor((desktop.h - 198) / #activities))
  if panelWidth < 280 or rowHeight < 36 then return false end
  local panelHeight = 72 + rowHeight * #activities + 14
  local pillWidth, pillHeight = 150, 36
  local centerX = desktop.x + desktop.w / 2
  local panel = hs.canvas.new({
    x = math.floor(centerX - panelWidth / 2), y = math.floor(desktop.y + (desktop.h - panelHeight) / 2),
    w = panelWidth, h = panelHeight,
  })
  session.panel = panel
  if not panel then return false end

  local inset, contentWidth = 26, panelWidth - 52
  local elements = {
    box(panelWidth, panelHeight, 20, panelColors),
    textElement("title", "Other things to do", { x = inset, y = 23, w = contentWidth, h = 39 },
      30, titleColor),
  }
  for i, activity in ipairs(activities) do
    local centerY = 72 + (i - 0.5) * rowHeight
    elements[#elements + 1] = {
      type = "circle", action = "fill", fillColor = { hex = activity.bullet },
      center = { x = inset + 6, y = centerY }, radius = 4.5,
    }
    elements[#elements + 1] = textElement("activity" .. i, activity.label,
      { x = inset + 26, y = centerY - 11, w = contentWidth - 26, h = 25 }, 17, titleColor)
  end
  style(panel):appendElements(elements)

  local pill = hs.canvas.new({
    x = math.floor(centerX - pillWidth / 2), y = desktop.y + desktop.h - pillHeight - 12,
    w = pillWidth, h = pillHeight,
  })
  session.pill = pill
  if not pill then return false end
  local countdown = textElement("countdown", "", { x = 6, y = 9, w = pillWidth - 12, h = 20 },
    14, accent)
  countdown.textAlignment = "center"
  style(pill):appendElements(box(pillWidth, pillHeight, 18, pillColors), countdown)
  setCountdown(session, math.ceil(duration))

  panel:show()
  pill:show()
  return panel:isShowing() and pill:isShowing()
end

return function(host)
  local action = { name = "lock_input_temporarily" }
  local guard = host.inputGuard
  local active
  local types = hs.eventtap.event.types

  -- Ends the session without releasing (also what shutting down does).
  local function tearDown()
    local session = active
    if not session then return end
    active = nil
    if session.tap then session.tap:stop() end
    if session.timer then session.timer:stop() end
    if session.panel then session.panel:delete() end
    if session.pill then session.pill:delete() end
  end

  -- Ends the session because it is over; a live one releases its activation.
  local function finish()
    local session = active
    local done = session and not session.preview and session.release or nil
    tearDown()
    if done then done() end
  end

  local function startInputTap(session)
    local pointer = hs.mouse.absolutePosition()
    return guard.start(function(event, kind)
      if active ~= session or now() >= session.deadline then return false end
      if kind == types.mouseMoved or kind == types.leftMouseDragged
          or kind == types.rightMouseDragged or kind == types.otherMouseDragged
          or kind == types.tabletPointer then
        local point = event:location()
        if point.x ~= pointer.x or point.y ~= pointer.y then hs.mouse.absolutePosition(pointer) end
      end
      return true
    end)
  end

  local function refresh(session)
    if active ~= session then return end
    local seconds = math.ceil(session.deadline - now())
    if seconds <= 0 then return finish() end
    if session.tap and not guard.isHealthy(session.tap) then
      finish()
      hs.alert.show("Focus · Input lock ended because macOS stopped intercepting input.")
      return
    end
    setCountdown(session, seconds)
  end

  local function startLock(duration, preview)
    if active and not active.preview then return false end
    if type(duration) ~= "number" or duration <= 0 or duration ~= duration or duration == math.huge then
      return false, "Focus · Use a positive lock duration."
    end
    if not preview and hs.eventtap.isSecureInputEnabled() then
      return false, "Focus · Secure Input is active. The lock could not start."
    end
    local screen = hs.screen.mainScreen()
    if not screen then return false end

    tearDown()
    local session = { preview = preview }
    active = session
    local rendered, showing = pcall(showOverlays, session, screen:frame(), duration)
    if not rendered or not showing then
      tearDown()
      if not rendered then print("[focus] " .. tostring(showing)) end
      return false, "Focus · Could not display the lock."
    end

    session.deadline = now() + duration
    session.timer = hs.timer.doEvery(0.2, function() refresh(session) end)
    if not preview then
      local tap, message = startInputTap(session)
      if not tap then
        tearDown()
        return false, message
      end
      session.tap = tap
    end
    return true
  end

  local function showLock(duration, preview)
    local started, message = startLock(duration, preview)
    if message then hs.alert.show(message) end
    return started
  end

  function action.activate(_sighting, release)
    if showLock(LOCK_SECONDS, false) then
      active.release = release
      return true
    end
    release()                      -- an action that could not start must not hold a lockdown
    return false
  end

  function action.resume(release)
    return action.activate(nil, release)
  end

  function action.preview(duration)
    return showLock(duration or 12, true)
  end

  function action.isPreviewing()
    return active ~= nil and active.preview == true
  end

  action.stop = tearDown          -- shutting down never releases

  return action
end
