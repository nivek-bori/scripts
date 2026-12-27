-- Isolated live check of the one-screen proof window, run inside a throwaway Hammerspoon started by live_window.sh.
-- Settings, AppleScript, URL opening and the input tap are faked before the project loads; it never calls hswindow().
-- hs.pasteboard is loaded first, as in Kevin's setup, so WebKit's URLs arrive as tables and the URL fix is exercised.
require("hs.pasteboard")
local logPath = FOCUS_LIVE_DIR .. "/log.txt"
local function log(line)
  local file = io.open(logPath, "a")
  if file then file:write(line, "\n"); file:close() end
end
log("SENTINEL")

FOCUS_LIVE = { timers = {} }                 -- global, so the timers and the webview are not collected
local exiting = false
local function quit()
  if exiting then return end
  exiting = true
  log("EXIT")
  FOCUS_LIVE.timers.exit = hs.timer.doAfter(0.3, function() os.exit(0) end)
end
local function guarded(fn)
  return function(...)
    local ok, err = xpcall(fn, debug.traceback, ...)
    if not ok then
      log("ERROR " .. tostring(err):gsub("\n", " | "))
      quit()
    end
  end
end
local function expect(name, condition)
  log((condition and "PASS " or "FAIL ") .. name)
end
local function after(seconds, fn)
  FOCUS_LIVE.timers[#FOCUS_LIVE.timers + 1] = hs.timer.doAfter(seconds, guarded(fn))
end
local function timed(fn)
  local started = hs.timer.absoluteTime()
  local result = fn()
  return result, (hs.timer.absoluteTime() - started) / 1e6
end

local RESUME = "Please describe the activity again to resume verification."
local ACTIVE_KEY = "focus.activeActions.v1"

guarded(function()
  FOCUS_LIVE.timers.watchdog = hs.timer.doAfter(28, function() log("ERROR watchdog"); quit() end)

  -- 1. Nothing real is touched: in-memory settings, no AppleScript, no URL opening, no input tap, no reload.
  local memory = {}
  if FOCUS_LIVE_SCENARIO == "resumed" then memory[ACTIVE_KEY] = { version = 1, names = { "require_progress_proof" } } end
  hs.settings.get = function(key) return memory[key] end
  hs.settings.set = function(key, value) memory[key] = value end
  hs.settings.clear = function(key) memory[key] = nil; return true end
  hs.osascript.applescript = function(script)
    if script:find("return {u, id of selectedTab}", 1, true) then return true, { "https://example.com/", "tab-1" } end
    return true, false
  end
  hs.urlevent.openURL = function() return true end
  hs.urlevent.openURLWithBundle = function() return true end
  hs.eventtap.new = function()
    local tap = { enabled = false }
    function tap:start() self.enabled = true; return self end
    function tap:stop() self.enabled = false; return self end
    function tap:isEnabled() return self.enabled end
    return tap
  end
  hs.reload = function() log("FAIL reload called") end
  hs.closeConsole()

  -- 2. Keep the newest webview so the page can be read and clicked.
  local newWebview = hs.webview.new
  hs.webview.new = function(...)
    local webview = newWebview(...)
    FOCUS_LIVE.webview = webview
    return webview
  end

  -- 3. What is on screen, front to back (CGWindowList; no accessibility calls).
  local function listed()
    local front = {}
    for _, entry in ipairs(hs.window.list() or {}) do
      local layer = entry.kCGWindowLayer
      if layer == 0 and entry.kCGWindowIsOnscreen ~= false then front[#front + 1] = entry end
    end
    return front
  end
  local function isPanel(entry)
    return entry.kCGWindowOwnerName == "Hammerspoon" and entry.kCGWindowName == "Focus proof"
  end
  local function panelOnScreen()
    for _, entry in ipairs(listed()) do if isPanel(entry) then return entry end end
  end
  local function order(label)
    local parts = {}
    for i, entry in ipairs(listed()) do
      if i > 5 then break end
      parts[#parts + 1] = string.format("%s: %s (layer %s)", tostring(entry.kCGWindowOwnerName),
        tostring(entry.kCGWindowName or "?"), tostring(entry.kCGWindowLayer))
    end
    log("ORDER " .. label .. " │ " .. table.concat(parts, " │ "))
  end
  local function hammerspoonInFront()
    local front = hs.application.frontmostApplication()
    return front ~= nil and front:pid() == hs.processInfo.processID
  end
  local function frontName()
    local front = hs.application.frontmostApplication()
    return front and front:name() or "none"
  end
  local function saved()
    local value = memory[ACTIVE_KEY]
    return type(value) == "table" and type(value.names) == "table" and table.concat(value.names, ",") or ""
  end

  -- 4. The checks. opts: label ("Preview" | "Live"), feedback, ms, snapshot, menuTitle.
  local function checks(name, opts, continue)
    return function()
      order(name)
      local first = listed()[1]
      expect(name .. ": in front, at the normal level (Hammerspoon's Focus proof, CG layer 0, is the frontmost window)",
        first ~= nil and isPanel(first) and first.kCGWindowLayer == 0)
      if opts.ms then expect(string.format("%s: no freeze (%.1f ms)", name, opts.ms), opts.ms < 500) end
      expect(name .. ": no console", hs.console.hswindow() == nil)
      if opts.menuTitle then
        local title = focus.testUIMenu and focus.testUIMenu:title()
        log("INFO " .. name .. ": menu title " .. tostring(title))
      end
      if opts.snapshot then
        local panel = panelOnScreen()
        local image = panel and hs.window.snapshotForID(panel.kCGWindowNumber)
        local ok = image and image:saveToFile(FOCUS_LIVE_DIR .. "/snapshot.png")
        expect(name .. ": window snapshot saved", ok == true)
      end
      local script = [[JSON.stringify({ ready: document.readyState,
        brand: document.querySelector('.brand').textContent.trim(),
        live: document.getElementById('preview').hidden, preview: !document.getElementById('preview').hidden,
        feedback: document.getElementById('notice').hidden ? '' : document.getElementById('notice-text').textContent,
        focus: document.hasFocus() })]]
      FOCUS_LIVE.webview:evaluateJavaScript(script, guarded(function(result)
        local page = type(result) == "string" and hs.json.decode(result) or {}
        local labelOK = true
        if opts.label == "Preview" then labelOK = page.preview == true and page.live == false end
        if opts.label == "Live" then labelOK = page.live == true and page.preview == false end
        local feedbackOK = not opts.feedback or (type(page.feedback) == "string" and page.feedback:find(opts.feedback, 1, true) ~= nil)
        expect(string.format("%s: rendered (readyState=%s, brand=%s, title bar=%s, notice=%s)", name,
          tostring(page.ready), tostring(page.brand), page.preview and "Preview" or (page.live and "live" or "none"),
          tostring(page.feedback)),
          page.ready == "complete" and page.brand == "Focus proof" and labelOK and feedbackOK)
        log("INFO " .. name .. ": keyboard focus in the page: " .. tostring(page.focus))
        continue()
      end))
    end
  end

  local focus
  local function finish()
    if focus.actions.require_progress_proof then focus.actions.require_progress_proof.stop() end
    pcall(focus.engine.stop)                   -- leave nothing running before quitting
    quit()
  end

  local function clickHide(name, continue)
    FOCUS_LIVE.webview:evaluateJavaScript(     -- Command-M hides a live panel
      "document.dispatchEvent(new KeyboardEvent('keydown', {key: 'm', metaKey: true, cancelable: true})); true")
    after(0.6, function()
      expect(name .. ": hidden (no on-screen Focus proof window)", panelOnScreen() == nil)
      expect(name .. ": the proof is still active (" .. saved() .. ")", saved() == "require_progress_proof")
      expect(name .. ": the lockdown is still on", focus.engine.status().lockedDown == true)
      continue()
    end)
  end

  -- What the lockdown passes when it has seen and closed a listed tab; only that brings the window forward.
  local SIGHTING = { rule = { domain = "youtube.com" }, url = "https://www.youtube.com/watch?v=x",
    host = "www.youtube.com", tabID = "tab-1", browser = "dia", pid = 1 }

  local function hideSteps()
    clickHide("hide 1", function()
      local _, ms = timed(function() return focus.actions.require_progress_proof.onDistractionBlocked(SIGHTING) end)
      after(0.6, checks("hide 2 onDistractionBlocked", { label = "Live", ms = ms }, function()
        clickHide("hide 3", function()
          local shown, showMs = timed(focus.showProof)
          expect("hide 3: showProof returns true", shown == true)
          after(0.6, checks("hide 3 showProof", { label = "Live", ms = showMs }, function()
            clickHide("hide 4", function()
              local opened, previewMs = timed(focus.preview)
              expect("hide 4: preview returns false", opened == false)
              after(0.6, checks("hide 4 preview", { label = "Live", ms = previewMs }, finish))
            end)
          end))
        end)
      end))
    end)
  end

  local config = dofile(FOCUS_ROOT .. "/config.lua")
  local function load() return assert(loadfile(FOCUS_ROOT .. "/main.lua"))({ config = config }) end

  -- Two fake attachments rendered into the page grow the window by at least 40 px, keeping it vertically centred.
  local function grows(continue)
    -- Attachments are on the second step: continue with an activity that asks for no text.
    FOCUS_LIVE.webview:evaluateJavaScript([[document.querySelector('input[value="art"]').click();
      document.getElementById('verify').click(); true]])
    after(0.8, function()
      local before = FOCUS_LIVE.webview:frame()
      FOCUS_LIVE.webview:evaluateJavaScript([[renderFocus({preview: false, attachments: [
        {id: 1, name: 'handoff-draft.png', kind: 'screenshot'}, {id: 2, name: 'decisions.txt', kind: 'upload'}]}); true]])
      after(0.8, function()
        local now = FOCUS_LIVE.webview:frame()
        local screen = (hs.screen.mainScreen() or hs.screen.primaryScreen()):frame()
        local centre, screenCentre = now.y + now.h / 2, screen.y + screen.h / 2
        expect(string.format("resize: two attachments grow the window (%d -> %d, centre %.1f, screen centre %.1f)",
          before.h, now.h, centre, screenCentre), now.h >= before.h + 40 and math.abs(centre - screenCentre) <= 1)
        continue()
      end)
    end)
  end

  -- The shortcut's toggle on a live window: hide, then show again.
  local function toggles(continue)
    local hidden = focus.toggleProof()
    expect("toggle on a showing live window hides it (" .. tostring(hidden) .. ")", hidden == "hidden")
    after(0.6, function()
      expect("toggle: hidden (no on-screen Focus proof window)", panelOnScreen() == nil)
      local shown = focus.toggleProof()
      expect("toggle on a hidden live window shows it (" .. tostring(shown) .. ")", shown == "shown")
      after(0.6, checks("toggle shown", { label = "Live" }, continue))
    end)
  end

  if FOCUS_LIVE_SCENARIO == "preview-live" then
    focus = load()
    log("PASS loaded")
    after(1.5, function()
      local toggled, toggleMs = timed(focus.toggleProof)
      expect("toggle with nothing open opens a preview (" .. tostring(toggled) .. ")", toggled == "opened")
      after(1.5, checks("toggle preview", { label = "Preview", ms = toggleMs }, function()
        local closed = focus.toggleProof()
        expect("toggle in a preview closes it (" .. tostring(closed) .. ")", closed == "closed")
        after(1, function()
      expect("the toggled preview closed", panelOnScreen() == nil and not focus.actions.require_progress_proof.isPreviewing())
      local opened, ms = timed(focus.preview)
      expect("preview returns true", opened == true)
      after(1.5, checks("preview", { label = "Preview", ms = ms }, function()
        FOCUS_LIVE.webview:evaluateJavaScript("document.getElementById('close').click(); true")
        after(1, function()
          expect("the preview closed", panelOnScreen() == nil and not focus.actions.require_progress_proof.isPreviewing())
          local fired, fireMs = timed(function() return focus.fire("https://www.youtube.com/watch?v=x") end)
          expect("fire returns true", fired == true)
          after(1.5, checks("live", { label = "Live", ms = fireMs, snapshot = true,
            menuTitle = "Focus proof" }, function() grows(function() toggles(hideSteps) end) end))
        end)
      end))
        end)
      end))
    end)
  elseif FOCUS_LIVE_SCENARIO == "resumed" then
    local ms
    focus, ms = timed(load)
    log("PASS loaded")
    expect(string.format("resumed: no freeze on load (%.1f ms)", ms), ms < 500)
    local early = panelOnScreen()
    log("INFO resumed: panel on screen right after loading: " .. tostring(early ~= nil))
    after(2, function()
      order("resumed in front")
      local panel = panelOnScreen()
      expect("resumed: the panel is on screen at CG layer 0", panel ~= nil and panel.kCGWindowLayer == 0)
      expect("resumed: Hammerspoon is the frontmost app 2 s later (front: " .. frontName() .. ")",
        hammerspoonInFront())
      expect("resumed: the shortcut does nothing before step 1", focus.toggleProof() == false and panelOnScreen() ~= nil)
      expect("resumed: the console stayed closed", hs.console.hswindow() == nil)
      local shown, showMs = timed(focus.showProof)
      expect("resumed: showProof returns true", shown == true)
      after(1, checks("resumed showProof", { feedback = RESUME, ms = showMs, snapshot = true, menuTitle = "Focus proof" },
        function()
          local opened, previewMs = timed(focus.preview)
          expect("preview returns false with a live proof", opened == false)
          after(1, checks("resumed preview", { feedback = RESUME, ms = previewMs }, finish))
        end))
    end)
  else
    log("ERROR unknown scenario " .. tostring(FOCUS_LIVE_SCENARIO))
    quit()
  end
end)()
