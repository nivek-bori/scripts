-- The proof window: a normal-level Hammerspoon webview showing clover.html, bridged to the action's dispatch.
-- It is brought forward only when the trigger activates the action, when a listed distraction is seen and closed,
-- when it is called forward (the shortcut, the menu's Show, a preview), and when a capture started from it hands
-- back. After step 1 nothing else raises it: not a tab that could not be read, waking the Mac, a notice, a render,
-- a resize or a timer, and other windows may cover it.
-- It lives on one Space and moves to the current one whenever it is brought forward.
-- Its height follows the page's panel, and it stays vertically centred on its screen.
-- While the screen is recorded it is hidden, and the record timer (top right) offers Stop.
local sourceDir = assert(debug.getinfo(1, "S").source:match("^@(.+)/[^/]+$"))
local channel = "focusProof"
local kinds = { screenshot = true, photo = true, record = true, upload = true, paste = true }
local answerFields = { activity = true, task = true, step = true, summary = true }
local sources = { photos = true, file = true }
local simpleActions = { cancelCapture = true, closePreview = true, finishRecording = true, hide = true,
  removeRecording = true, verifyRecording = true, cancelCheck = true, planned = true }
local fieldOf = { verify = "answers", capture = "kind", remove = "id", resize = "height", chooseRecording = "source" }
local WIDTH, FIRST_HEIGHT = 520, 600
local LOCK_COMMANDS = { "left", "right", "up", "down", "delete" }
local PROBE_TICKS, SILENT_TICKS, REOPEN_TICKS, TAP_RETRY_TICKS = 5, 10, 25, 10

-- Some Hammerspoon modules (hs.pasteboard, which Kevin's dictation script loads) make WebKit's URLs
-- reach Lua as { url = "about:blank" } tables instead of strings. Compare the text either way.
local function urlText(value)
  if type(value) == "table" then value = value.url end
  return type(value) == "string" and value or nil
end

local function readFile(filename)
  local file = io.open(sourceDir .. "/" .. filename, "rb")
  if not file then return nil end
  local contents = file:read("*a")
  file:close()
  return contents
end

local function screenFrame()
  local screen = hs.screen.mainScreen() or hs.screen.primaryScreen()
  return screen and screen:frame() or nil
end

-- Centred on the main screen. `height` defaults to the first frame's; the page corrects it at once.
local function panelFrame(screen, height)
  if not screen then return nil end
  local width = math.min(WIDTH, math.max(1, screen.w - 24))
  height = math.min(height or FIRST_HEIGHT, math.max(1, screen.h - 24))
  return { x = screen.x + (screen.w - width) // 2, y = screen.y + (screen.h - height) // 2,
    w = width, h = height }
end

-- The page's height, fitted to the screen and vertically centred on it, at least 12 pt inside its frame.
local function fittedFrame(frame, screen, height)
  local h = math.min(math.ceil(height), screen.h - 24)
  if math.abs(h - frame.h) < 2 then return nil end
  local y = screen.y + (screen.h - h) // 2
  y = math.max(screen.y + 12, math.min(y, screen.y + screen.h - 12 - h))
  return { x = frame.x, y = y, w = frame.w, h = h }
end

-- Hammerspoon is a background app: its window opens underneath the app in use unless Hammerspoon is activated,
-- and activating Hammerspoon before its window is visible does nothing. So set the level and show it, then focus.
-- The level is normal: once forward, other apps' windows may cover it.
-- Never open or launch Hammerspoon through hs.application here (that opens the Hammerspoon Console),
-- and never ask the webview for its hs.window (that freezes Hammerspoon for about 1.5 s).
local origin

local function present(window)
  local front = hs.application.frontmostApplication()
  if front and front:pid() ~= hs.processInfo.processID then origin = front end
  window:level(hs.drawing.windowLevels.normal)
  window:show()
  hs.focus()
end

-- The window steps aside while a capture uses another window (the screenshot overlay, the camera, Photos, the file picker)
-- and while the screen is recorded, until Stop (then it shows "Preparing the recording…").
local function recordingScreen(snapshot)
  return snapshot ~= nil and snapshot.busy == "record" and snapshot.finishing ~= true
end

local function stepsAside(snapshot)
  if snapshot == nil then return false end
  local busy = snapshot.busy
  return busy == "screenshot" or busy == "photo" or busy == "upload" or sources[busy] == true
    or recordingScreen(snapshot)
end

local function onScreen(frame)
  for _, screen in ipairs(hs.screen.allScreens()) do
    local area = screen:frame()
    if frame.x >= area.x and frame.x + frame.w <= area.x + area.w
        and frame.y >= area.y and frame.y + frame.h <= area.y + area.h then return true end
  end
  return false
end

local function wholeNumber(value, low, high)
  return type(value) == "number" and value == value and value % 1 == 0 and value >= low and value <= high
end

local function validMessage(body, preview)
  local action = body.action
  if action == "closePreview" and not preview then return false end
  if (action == "hide" or action == "planned") and preview then return false end
  local field = fieldOf[action]
  if not (field or simpleActions[action]) then return false end
  for key in pairs(body) do
    if key ~= "action" and key ~= field then return false end
  end
  if action == "capture" then return kinds[body.kind] == true end
  if action == "remove" then return wholeNumber(body.id, 1, 1e9) end
  if action == "chooseRecording" then return sources[body.source] == true end
  if action == "resize" then
    local height = body.height
    return type(height) == "number" and height == height and height >= 200 and height <= 4000
  end
  if action == "verify" then
    if type(body.answers) ~= "table" then return false end
    for key, value in pairs(body.answers) do
      if not answerFields[key] or type(value) ~= "string" then return false end
    end
  end
  return true
end

-- `options.recordTimer` replaces the record timer, for tests.
return function(options)
  local view = {}
  local timer = options and options.recordTimer
  local inputGuard = options and options.inputGuard
  local suspended = options and options.suspended or function() return false end
  local makeLock = dofile(sourceDir .. "/../trigger/focus_lock.lua")
  local lock
  local quiet, tapWait = 0, 0
  if timer == nil then
    local ok, made = pcall(function() return dofile(sourceDir .. "/record_timer.lua")() end)
    if ok then timer = made else print("[focus] record timer unavailable: " .. tostring(made)) end
  end
  local dispatch, latest, current, closeTimer
  local controller
  local revision = 0
  local tucked = false -- hidden from the page (Command-M and the like): renders still reach it, only focus() shows it

  local function hammerspoonInFront()
    local front = hs.application.frontmostApplication()
    return front ~= nil and front:pid() == hs.processInfo.processID
  end

  -- Once per window, 0.8 s after it opens: the work page or a closing menu may have taken focus meanwhile.
  local function reassert(instance)
    if current ~= instance then return end
    instance.focusTimer = nil
    if tucked or not latest or stepsAside(latest) or suspended() or hammerspoonInFront() then return end
    present(instance.window)
  end

  local function flush(instance)
    if current ~= instance or not instance.ready or instance.failed or instance.sending
        or instance.revision == revision or latest.busy == "screenshot" then return end
    local json = hs.json.encode(latest)
    if not json then return end
    -- Keep every value in the JSON grammar, including literal line separators and markup.
    json = json:gsub("\226\128\168", "\\u2028"):gsub("\226\128\169", "\\u2029")
      :gsub("<", "\\u003c"):gsub(">", "\\u003e"):gsub("&", "\\u0026")
    instance.revision, instance.sending = revision, true
    instance.window:evaluateJavaScript("window.renderFocus(" .. json .. "); true", function(result)
      if current ~= instance then return end
      instance.sending = false
      -- Hammerspoon 1.1.1 supplies an NSError table even on success.
      instance.failed = result ~= true
      if result == true then instance.rendered, quiet = true, 0 end
      flush(instance)
    end)
  end

  -- The page asked for its panel's height: resize the window in place, without presenting or focusing it.
  local function resize(instance, height)
    local screen = instance.screen or screenFrame()
    local frame = screen and instance.window:frame()
    if type(frame) ~= "table" then return end
    local fitted = fittedFrame(frame, screen, height)
    if fitted then instance.window:frame(fitted) end
  end

  -- The record timer shows exactly while the screen is recorded; its Stop finishes the recording.
  local function syncTimer()
    if not timer then return end
    if recordingScreen(latest) then
      pcall(timer.show, function()
        if dispatch and recordingScreen(latest) then dispatch({ action = "finishRecording" }) end
      end)
    else
      pcall(timer.hide)
    end
  end

  local function discard()
    if timer then pcall(timer.hide) end
    local instance = current
    current = nil
    if not instance then return end
    controller:setCallback(nil)
    if instance.focusTimer then instance.focusTimer:stop() end
    instance.window:windowCallback(nil):navigationCallback(nil):policyCallback(nil)
    instance.window:deleteOnClose(false):hide():delete()
  end

  local function open()
    quiet = 0
    local screen = screenFrame()
    local frame = panelFrame(screen)
    local html = frame and readFile("clover.html")
    if not html then return nil end
    local font = readFile("assets/dm-sans.woff2")
    html = html:gsub("__DM_SANS_BASE64__", font and hs.base64.encode(font) or "")
    -- Hammerspoon retains native content controllers for its Lua state's lifetime.
    controller = controller or hs.webview.usercontent.new(channel)
    local window = hs.webview.new(frame, {
      privateBrowsing = true,
      javaScriptCanOpenWindowsAutomatically = false,
      developerExtrasEnabled = false,
    }, controller)
    if not window then return nil end
    local preview = latest.preview == true
    local background = not preview and suspended()
    local instance = { window = window, screen = screen }
    local loadingHTML = true
    current = instance
    controller:setCallback(function(message)
      if current ~= instance or instance.failed or type(message) ~= "table"
          or message.name ~= channel or message.webView ~= window
          or type(message.frameInfo) ~= "table" or message.frameInfo.mainFrame ~= true then return end
      local body = message.body
      if body == "ready" then
        if not instance.ready then
          instance.ready, loadingHTML = true, false
          flush(instance)
        end
        return
      end
      if not instance.ready or type(body) ~= "table" or not validMessage(body, preview) then return end
      if body.action == "resize" then return resize(instance, body.height) end -- the view's own; never dispatched
      if dispatch then dispatch(body) end
    end)
    window:windowStyle(preview and { "borderless", "closable" } or { "borderless" })
      :transparent(true):shadow(false):allowTextEntry(true):closeOnEscape(preview):deleteOnClose(true)
      :allowNewWindows(false):allowNavigationGestures(false)
      :behaviorAsLabels({ "moveToActiveSpace", "fullScreenAuxiliary" })
      :level(hs.drawing.windowLevels.normal)
      :windowTitle("Focus proof")
      :policyCallback(function(event, source, info)
        if current ~= instance or source ~= window or type(info) ~= "table" then return false end
        if event == "navigationAction" and loadingHTML and info.navigationType == "other"
            and info.request and urlText(info.request.URL) == "about:blank"
            and (not info.targetFrame or info.targetFrame.mainFrame) then
          loadingHTML = false
          return true
        end
        return event == "navigationResponse" and not instance.ready
          and info.forMainFrame == true and info.response and urlText(info.response.URL) == "about:blank" or false
      end)
      :navigationCallback(function(event, source)
        if current ~= instance or source ~= window then return true end
        if event == "didFailNavigation" or event == "didFailProvisionalNavigation" then
          if not instance.ready then instance.failed = true end
          return true
        end
      end)
      :windowCallback(function(event, source, state)
        if current ~= instance or source ~= window then return end
        if event == "focusChange" then instance.focused = state end
        if event ~= "closing" then return end
        current = nil
        if instance.focusTimer then instance.focusTimer:stop(); instance.focusTimer = nil end
        controller:setCallback(nil)
        -- Hammerspoon deletes the native window after this callback returns.
        if preview then
          local timer
          timer = hs.timer.doAfter(0, function()
            if closeTimer ~= timer then return end
            closeTimer = nil
            if latest and latest.preview == true and dispatch then dispatch({ action = "closePreview" }) end
          end)
          closeTimer = timer
        end
      end)
    window:html(html)
    tucked = false
    if stepsAside(latest) then return instance end
    if background then
      window:level(hs.drawing.windowLevels.normal)
      window:show()
    else
      present(window)
      instance.focusTimer = hs.timer.doAfter(0.8, function() reassert(instance) end)
    end
    return instance
  end

  local function usable()
    return current ~= nil and current.rendered == true and not current.failed and quiet < SILENT_TICKS
      and latest ~= nil and not stepsAside(latest) and not suspended()
  end

  local lockTarget = {
    status = function() return usable() and "ready" or "waiting" end,
    isFocused = function() return current ~= nil and current.focused == true and hammerspoonInFront() end,
    contains = function(point)
      local frame = current and current.window:frame()
      return type(frame) == "table" and point.x >= frame.x and point.x < frame.x + frame.w
        and point.y >= frame.y and point.y < frame.y + frame.h
    end,
    show = function() present(current.window) end,
  }

  local function probe(instance)
    instance.window:evaluateJavaScript("true", function(result)
      if current ~= instance then return end
      if result == true then quiet = 0 else instance.failed = true end
    end)
  end

  local function holdLock()
    if suspended() or stepsAside(latest) then return lock.stopTap() end
    quiet = quiet + 1
    if quiet >= REOPEN_TICKS then
      discard()
      open()
      return
    end
    if not usable() then return end
    if quiet == PROBE_TICKS then probe(current) end
    if tapWait > 0 then
      tapWait = tapWait - 1
    elseif not lock.startTap() then
      tapWait = TAP_RETRY_TICKS
    end
    if not onScreen(current.window:frame()) then view.focus() end
    lock.present()
  end

  function view.setLocked(on)
    if on == (lock ~= nil) then return end
    if not on then
      lock.stop()
      lock = nil
      return
    end
    quiet, tapWait = 0, 0
    lock = makeLock(inputGuard, lockTarget, { commands = LOCK_COMMANDS, keepDrags = true })
    lock.start(holdLock)
  end

  function view.bind(handler)
    assert(type(handler) == "function", "Expected a Focus proof dispatcher")
    dispatch = handler
  end

  function view.render(snapshot)
    local previous = latest
    latest = snapshot
    revision = revision + 1
    syncTimer()
    if closeTimer then return end
    if not previous then
      open()
      return
    end
    local instance = current
    if not instance then return end
    -- Step aside so the panel is not in the screenshot or the recording, and not over the file picker or the camera.
    local wasAway, nowAway = stepsAside(previous), stepsAside(snapshot)
    if nowAway and not wasAway then
      instance.window:hide()
    elseif wasAway and not nowAway and not tucked then
      present(instance.window)
    end
    flush(instance)
  end

  function view.focus()
    if not latest or closeTimer or stepsAside(latest) then return end
    if current and current.failed then discard() end
    if not current then
      open()
      return
    end
    -- Centre on the main screen, both ways, keeping the height the page asked for.
    local screen = screenFrame()
    local now = current.window:frame()
    local frame = panelFrame(screen, type(now) == "table" and now.h or nil)
    if frame then
      current.screen = screen
      current.window:frame(frame)
    end
    tucked = false
    present(current.window)
  end

  -- A window exists, Hide has not tucked it away, it has not stepped aside for a capture or a screen recording, and
  -- Hammerspoon is in front (a window buried behind other apps counts as not showing, so the shortcut brings it forward).
  function view.isShowing()
    return current ~= nil and not tucked and latest ~= nil and not stepsAside(latest)
      and hammerspoonInFront()
  end

  function view.hide()
    local instance = current
    if not instance then return end
    instance.window:hide()
    tucked = true
    if instance.focusTimer then instance.focusTimer:stop(); instance.focusTimer = nil end
    if origin and hammerspoonInFront() then pcall(origin.activate, origin) end
  end

  function view.close()
    view.setLocked(false)
    latest, tucked = nil, false
    if closeTimer then closeTimer:stop(); closeTimer = nil end
    discard()
  end

  return view
end
