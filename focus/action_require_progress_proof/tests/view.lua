-- Tests for view.lua, the proof window adapter. No native windows, timers, files or settings are used.
-- The fake hs enforces the fix for the window that opened underneath: normal level (never floating), show(),
-- hs.focus(), no hs.application except frontmostApplication, and never hswindow().
local windows, timers, messages = {}, {}, {}
local desktop = { x = -1440, y = 24, w = 1440, h = 876 }
local template = '<style>src:url("data:font/woff2;base64,__DM_SANS_BASE64__")</style>'
local font = "\0bin"
local reads, controllers, focusCalls = 0, 0, 0
local HAMMERSPOON, OTHER = 37, 99
local frontPid = OTHER
local NORMAL = 0

local function encode(value)
  local kind = type(value)
  if kind == "boolean" or kind == "number" then return tostring(value) end
  if kind == "string" then
    local escapes = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n" }
    return '"' .. value:gsub('[%z\1-\31"\\]', function(char)
      return escapes[char] or ("\\u%04x"):format(char:byte())
    end) .. '"'
  end
  assert(kind == "table")
  local fields = {}
  for key, item in pairs(value) do fields[#fields + 1] = encode(key) .. ":" .. encode(item) end
  table.sort(fields)
  return "{" .. table.concat(fields, ",") .. "}"
end

local function windowFactory(frame, preferences, controller)
  local window = {
    placement = frame, preferences = preferences, controller = controller, calls = {},
    shows = 0, hides = 0, levels = {},
  }
  for _, option in ipairs({
    "windowStyle", "transparent", "shadow", "allowTextEntry", "closeOnEscape", "deleteOnClose",
    "allowNewWindows", "allowNavigationGestures", "behaviorAsLabels", "windowTitle",
    "policyCallback", "navigationCallback", "windowCallback",
  }) do
    window[option] = function(self, value)
      self[option .. "Value"] = value
      return self
    end
  end
  function window:level(value)
    self.levels[#self.levels + 1] = value
    self.levelValue = value
    return self
  end
  function window:frame(newFrame)
    if newFrame == nil then
      local p = self.placement
      return { x = p.x, y = p.y, w = p.w, h = p.h }
    end
    self.placement = newFrame
    self.frames = (self.frames or 0) + 1
    return self
  end
  function window:html(html) self.markup = html; return self end
  function window:show() self.visible = true; self.shows = self.shows + 1; return self end
  function window:hide() self.visible = false; self.hides = self.hides + 1; return self end
  function window:hswindow() error("view must not call hswindow()") end
  function window:evaluateJavaScript(script, callback)
    assert(not self.deleted)
    self.calls[#self.calls + 1] = { script = script, callback = callback }
    return self
  end
  function window:delete()
    self.deleted, self.visible = true, false
    if self.windowCallbackValue then self.windowCallbackValue("closing", self) end
  end

  function window:closeFromOS()
    self.windowCallbackValue("closing", self)
    assert(self.deleteOnCloseValue)
    self.deleted, self.visible = true, false
  end
  windows[#windows + 1] = window
  return window
end

local env = setmetatable({
  hs = {
    screen = { mainScreen = function() return { frame = function() return desktop end } end },
    processInfo = { processID = HAMMERSPOON },
    application = setmetatable({
      frontmostApplication = function() return { pid = function() return frontPid end } end,
    }, { __index = function(_, key) error("view must not use hs.application." .. key) end }),
    focus = function() focusCalls = focusCalls + 1; frontPid = HAMMERSPOON end, -- activates Hammerspoon
    drawing = { windowLevels = setmetatable({ normal = NORMAL }, {
      __index = function(_, key) error("view must not use windowLevels." .. tostring(key)) end }) },
    base64 = { encode = function(value) assert(value == font); return "AGJpbg==" end },
    json = { encode = encode },
    timer = {
      doAfter = function(delay, callback)
        assert(delay == 0 or delay == 0.8, "unexpected timer delay " .. tostring(delay))
        local timer = { delay = delay, callback = callback, stop = function(self) self.stopped = true end }
        timers[#timers + 1] = timer
        return timer
      end,
    },
    webview = {
      new = windowFactory,
      usercontent = {
        new = function(name)
          assert(name == "focusProof")
          controllers = controllers + 1
          return { setCallback = function(self, callback) self.callback = callback; return self end }
        end,
      },
    },
  },
  io = {
    open = function(path, mode)
      assert(mode == "rb")
      assert(path == "action_require_progress_proof/clover.html" or path == "action_require_progress_proof/assets/dm-sans.woff2")
      reads = reads + 1
      local content = path:match("woff2$") and font or nil
      if path:match("clover.html$") then content = template end
      if not content then return nil end
      return { read = function(_, format) assert(format == "*a"); return content end, close = function() end }
    end,
  },
}, { __index = _G })

local function message(window, body, mainFrame, name)
  return { body = body, webView = window, frameInfo = { mainFrame = mainFrame ~= false },
    name = name or "focusProof" }
end

local function timersWith(delay)
  local found = {}
  for _, timer in ipairs(timers) do if timer.delay == delay then found[#found + 1] = timer end end
  return found
end
local function lastTimer(delay)
  local found = timersWith(delay)
  return found[#found]
end
local function pendingReasserts()
  local count = 0
  for _, timer in ipairs(timersWith(0.8)) do if not timer.stopped and not timer.fired then count = count + 1 end end
  return count
end
local function fire(timer) timer.fired = true; timer.callback() end
local function allNormal(window)
  for _, level in ipairs(window.levels) do if level ~= NORMAL then return false end end
  return #window.levels > 0
end
-- Counts of show() and hs.focus() since `mark`, to assert "presented" or "left alone".
local function mark(window) return { shows = window.shows, focus = focusCalls, levels = #window.levels } end
local function presentedSince(window, before, times)
  times = times or 1
  return window.shows == before.shows + times and focusCalls == before.focus + times
    and #window.levels == before.levels + times and window.levelValue == NORMAL
end
local function untouchedSince(window, before)
  return window.shows == before.shows and focusCalls == before.focus and #window.levels == before.levels
end

-- A fake record timer: one per view, shown while the screen is recorded.
local recordTimer = { shows = 0, hides = 0, showing = false }
function recordTimer.show(onStop)
  if recordTimer.showing then return true end
  recordTimer.shows, recordTimer.showing, recordTimer.onStop = recordTimer.shows + 1, true, onStop
  return true
end
function recordTimer.hide()
  if recordTimer.showing then recordTimer.hides = recordTimer.hides + 1 end
  recordTimer.showing = false
end
function recordTimer.isShowing() return recordTimer.showing end

local view = assert(loadfile("action_require_progress_proof/view.lua", "t", env))()({ recordTimer = recordTimer })
view.bind(function(body) messages[#messages + 1] = body end)
view.focus()
view.hide()
view.close()
assert(#windows == 0 and reads == 0 and focusCalls == 0, "factory, pre-render focus and hide must be lazy")
assert(view.isShowing() == false, "nothing is showing before a render")

-- 1. A live open: floating, shown once, focused once, one re-assert timer pending.
view.render({ preview = false, attachments = {}, feedback = "first" })
local window = assert(windows[1])
local post = window.controller.callback
local policy = window.policyCallbackValue
local home = { navigationType = "other", request = { URL = "about:blank" }, targetFrame = { mainFrame = true } }
assert(not policy("navigationAction", window, {
  navigationType = "other", request = { URL = "https://example.invalid" }, targetFrame = { mainFrame = true },
}))
assert(policy("navigationAction", window, home) and not policy("navigationAction", window, home))
assert(not policy("navigationAction", window, { navigationType = "reload", request = home.request }))
assert(not policy("newWindow", window, home))
assert(policy("navigationResponse", window, { forMainFrame = true, response = home.request }))
assert(window.preferences.privateBrowsing and not window.preferences.javaScriptCanOpenWindowsAutomatically)
assert(window.placement.x == -980 and window.placement.y == 24 + (876 - 600) // 2, "the first frame is centred")
assert(window.placement.w == 520 and window.placement.h == 600 and window.visible, "the first frame is 520 x 600")
assert(window.windowStyleValue[1] == "borderless" and not window.closeOnEscapeValue)
assert(window.transparentValue and window.allowTextEntryValue)
assert(window.levelValue == NORMAL and allNormal(window), "a live panel has the normal level")
assert(not window.allowNewWindowsValue and not window.allowNavigationGesturesValue)
assert(table.concat(window.behaviorAsLabelsValue, ",") == "moveToActiveSpace,fullScreenAuxiliary",
  "the window lives on one Space and moves to the current one when brought forward")
assert(window.markup:find("base64,AGJpbg==", 1, true))
assert(window.shows == 1 and window.hides == 0 and focusCalls == 1, "live open presents once")
assert(#timers == 1 and timers[1].delay == 0.8 and pendingReasserts() == 1, "one re-assert timer")
assert(view.isShowing() == true, "a presented live window is showing")
frontPid = OTHER
assert(window.visible and view.isShowing() == false, "a visible window behind another app is not showing")
frontPid = HAMMERSPOON

-- 2. The bridge: nothing before ready, strict messages after, hide only from a live page.
post(message(window, { action = "remove", id = 1 }))
post(message(window, { action = "hide" }))
post(message(window, { action = "resize", height = 500 }))
post(message(window, "ready", false))
post(message(window, "ready", true, "other"))
post(message({}, "ready"))
local hostile = '");alert(1);//</script>&\n' .. utf8.char(0x2028, 0x2029) .. "\\"
view.render({ preview = false, feedback = hostile })
assert(#window.calls == 0 and #messages == 0 and window.shows == 1)
assert(window.placement.h == 600, "a resize before ready is ignored")
post(message(window, "ready"))
post(message(window, "ready"))
assert(#window.calls == 1 and not policy("navigationResponse", window, { forMainFrame = true, response = home.request }))
assert(window.calls[1].script == 'window.renderFocus({"feedback":"\\");alert(1);//\\u003c/script\\u003e'
  .. '\\u0026\\n\\u2028\\u2029\\\\","preview":false}); true')
assert(not window.markup:find(hostile, 1, true))
post(message(window, { action = "closePreview" }))
post(message(window, { action = "unlock", verified = true }))
post(message(window, { action = "capture", kind = "upload", path = "/tmp/example" }))
post(message(window, { action = "verify", answers = { activity = "art", path = "/tmp/example" } }))
post(message(window, { action = "verify", answers = { activity = { command = "example" } } }))
post(message(window, { action = "verify", answers = { activity = "art" } }, false))
post(message(window, { action = "verify" }))
post(message(window, { action = "verify", answers = { activity = "art" }, extra = true }))
post(message(window, { action = "hide", now = true }))
-- The two-step messages are gone.
post(message(window, { action = "review", answers = { activity = "art" } }))
post(message(window, { action = "back" }))
-- remove carries exactly a whole, positive id.
for _, bad in ipairs({ { action = "remove" }, { action = "remove", id = "1" }, { action = "remove", id = 1.5 },
  { action = "remove", id = 0 }, { action = "remove", id = 0 / 0 }, { action = "remove", id = 1, kind = "upload" } }) do
  post(message(window, bad))
end
assert(#messages == 0)
local verifyBody = { action = "verify", answers = { activity = "work", task = hostile, step = "edit" } }
post(message(window, verifyBody))
assert(#messages == 1 and messages[1] == verifyBody, "verify with answers reaches dispatch")
local hideBody = { action = "hide" }
post(message(window, hideBody))
assert(#messages == 2 and messages[2] == hideBody, "a live page's hide reaches dispatch")
post(message(window, { action = "planned", now = true }))
assert(#messages == 2, "planned carries nothing else")
post(message(window, { action = "planned" }))
assert(#messages == 3 and messages[3].action == "planned", "a live page's planned reaches dispatch")
table.remove(messages)
local removeBody = { action = "remove", id = 3 }
post(message(window, removeBody))
assert(#messages == 3 and messages[3] == removeBody, "remove with an id reaches dispatch")
post(message(window, { action = "remove", id = 4.0 }))
assert(#messages == 4 and messages[4].id == 4, "a whole id that arrives as a float is accepted")
table.remove(messages); table.remove(messages)
-- The meditation messages: each with exactly its keys.
for _, body in ipairs({ { action = "chooseRecording", source = "photos" }, { action = "chooseRecording", source = "file" },
  { action = "removeRecording" }, { action = "verifyRecording" }, { action = "cancelCheck" } }) do
  post(message(window, body))
  assert(#messages == 3 and messages[3] == body, body.action .. " reaches dispatch")
  table.remove(messages)
end
for _, bad in ipairs({ { action = "chooseRecording" }, { action = "chooseRecording", source = "web" },
  { action = "chooseRecording", source = 1 }, { action = "chooseRecording", source = "file", path = "/x" },
  { action = "removeRecording", id = 1 }, { action = "verifyRecording", source = "file" },
  { action = "cancelCheck", now = true } }) do
  post(message(window, bad))
end
assert(#messages == 2, "malformed meditation messages are refused")

-- The page's height: resize is the view's own, never dispatched, and keeps the window vertically centred.
local function resized(height) post(message(window, { action = "resize", height = height })) end
local function centredTop(h) return 24 + (876 - h) // 2 end
local presentedBefore = mark(window)
resized(560.2)
assert(window.placement.h == 561 and window.placement.y == centredTop(561), "shrinks to the page, rounded up, centred")
assert(window.placement.w == 520 and window.placement.x == -980, "width and x unchanged")
resized(640)
assert(window.placement.h == 640 and window.placement.y == centredTop(640), "grows, centred")
local frames = window.frames
resized(640.6)
assert(window.frames == frames and window.placement.h == 640, "a change under 2 px is ignored")
resized(800)
assert(window.placement.h == 800 and window.placement.y == centredTop(800), "a tall page stays centred")
assert(window.placement.y >= 24 + 12 and window.placement.y + 800 <= 24 + 876 - 12, "and inside the screen")
resized(3000)
assert(window.placement.h == 876 - 24 and window.placement.y == 24 + 12, "capped at the screen, 12 pt from its edges")
for _, bad in ipairs({ { action = "resize", height = 199 }, { action = "resize", height = 4001 },
  { action = "resize", height = 0 / 0 }, { action = "resize", height = math.huge }, { action = "resize", height = "600" },
  { action = "resize" }, { action = "resize", height = 600, width = 624 } }) do
  post(message(window, bad))
end
assert(window.placement.h == 876 - 24, "out-of-range or malformed resizes change nothing")
resized(600)
assert(window.placement.h == 600 and window.placement.y == centredTop(600), "shrinking again centres again")
assert(#messages == 2, "resize never reaches dispatch")
assert(untouchedSince(window, presentedBefore), "resize neither presents nor focuses")
resized(200)
resized(600)

-- 3. The re-assert timer presents once more when another app took the front.
local before = mark(window)
frontPid = OTHER
fire(timers[1])
assert(presentedSince(window, before) and #timers == 1, "re-assert presents again, once, with no new timer")

-- 4. Renders keep flowing; view.focus() re-centres and presents without a timer.
view.render({ preview = false, feedback = "skip" })
view.render({ preview = false, attachments = { { id = 1, name = "proof.png", kind = "screenshot" } } })
assert(#window.calls == 1)
window.calls[1].callback(true, { code = 0 })
assert(#window.calls == 2 and window.calls[2].script:find("proof.png", 1, true))
desktop = { x = 0, y = 20, w = 1440, h = 876 }
before = mark(window)
view.focus()
assert(window.placement.x == 460 and window.placement.y == 20 + (876 - 600) // 2, "focus centres on both axes")
assert(window.placement.w == 520 and window.placement.h == 600, "focus keeps the page's height")
assert(presentedSince(window, before) and #timers == 1, "focus presents without a timer")
desktop = { x = 0, y = 500, w = 1440, h = 876 }
view.focus()
assert(window.placement.y == 500 + (876 - 600) // 2 and window.placement.h == 600, "focus centres on the current screen")
desktop = { x = -1440, y = 24, w = 1440, h = 876 }
view.focus()
before = mark(window)

-- 5. Captures that put another window in front hide the panel; leaving presents it again.
before = mark(window)
for _, attachment in ipairs({ "replacement.png", "replacement.png" }) do
  view.render({ preview = false, busy = "screenshot", attachments = { { id = 2, name = attachment, kind = "screenshot" } } })
  assert(not window.visible and view.isShowing() == false, "a screenshot steps the window aside")
  view.focus()
  assert(untouchedSince(window, before), "focus does nothing during a screenshot")
end
window.calls[2].callback(true)
assert(#window.calls == 2 and window.hides == 1, "no hidden-window render backlog")
view.render({ preview = false, attachments = { { id = 2, name = "replacement.png", kind = "screenshot" } } })
assert(window.visible and presentedSince(window, before) and #window.calls == 3, "leaving a screenshot presents")
view.render({ preview = false, busy = "screenshot", attachment = "replacement.png" })
window.calls[3].callback(true)
before = mark(window)
view.render({ preview = false, attachments = { { id = 2, name = "replacement.png", kind = "screenshot" } } })
assert(window.visible and presentedSince(window, before) and window.hides == 2, "cancel presents again")
window.calls[4].callback(true)

for _, busy in ipairs({ "photo", "upload", "photos", "file" }) do
  local hides = window.hides
  before = mark(window)
  view.render({ preview = false, busy = busy })
  assert(not window.visible and window.hides == hides + 1, busy .. " hides the floating panel")
  assert(view.isShowing() == false, busy .. " is not showing")
  view.focus()
  assert(untouchedSince(window, before), "focus does nothing during " .. busy)
  window.calls[#window.calls].callback(true)
  view.render({ preview = false })
  assert(window.visible and presentedSince(window, before), "leaving " .. busy .. " presents")
  window.calls[#window.calls].callback(true)
end
-- The eye check uses no other window, so the panel stays.
do
  local pasteBody = { action = "capture", kind = "paste" }
  local count = #messages
  post(message(window, pasteBody))
  assert(#messages == count + 1 and messages[#messages] == pasteBody, "paste reaches dispatch")
  messages[#messages] = nil
end
for _, busy in ipairs({ "setup", "check", "paste" }) do
  local hides = window.hides
  view.render({ preview = false, busy = busy })
  assert(window.visible and window.hides == hides, busy .. " keeps the panel up")
  window.calls[#window.calls].callback(true)
end
view.render({ preview = false })
window.calls[#window.calls].callback(true)
-- A screen recording: the window is hidden and the record timer offers Stop until the recording is finishing.
local hides = window.hides
before = mark(window)
assert(not recordTimer.showing and recordTimer.shows == 0, "no timer before a recording")
view.render({ preview = false, busy = "record", finishing = false, attachments = {} })
assert(not window.visible and window.hides == hides + 1, "a screen recording hides the window")
assert(recordTimer.showing and recordTimer.shows == 1, "the record timer shows")
assert(view.isShowing() == false, "not showing while the screen is recorded")
view.focus()
assert(untouchedSince(window, before), "focus does nothing while the screen is recorded")
view.render({ preview = false, busy = "record", feedback = "still recording" })
assert(recordTimer.shows == 1 and window.hides == hides + 1, "one timer, one hide, across renders")
fire(timers[1])
assert(untouchedSince(window, before), "no re-assert while the screen is recorded")
recordTimer.onStop()
assert(#messages == 3 and messages[3].action == "finishRecording", "Stop finishes the recording")
local keys = 0
for _ in pairs(messages[3]) do keys = keys + 1 end
assert(keys == 1, "Stop dispatches exactly { action = \"finishRecording\" }")
view.render({ preview = false, busy = "record", finishing = true })
assert(not recordTimer.showing and recordTimer.hides == 1, "finishing hides the timer")
assert(window.visible and presentedSince(window, before), "finishing presents the window again")
assert(view.isShowing() == true, "a finishing recording shows the window")
recordTimer.onStop()
assert(#messages == 3, "a stale Stop does nothing")
before = mark(window)
view.render({ preview = false, attachments = { { id = 3, name = "Screen recording.mov", kind = "record" } } })
assert(window.visible and untouchedSince(window, before), "the finished recording leaves the window as it is")
-- A recording that fails comes back with its message.
view.render({ preview = false, busy = "record" })
assert(not window.visible and recordTimer.showing and recordTimer.shows == 2, "a second recording hides it again")
view.render({ preview = false, feedback = "The screen recording stopped unexpectedly. Try again.", rejected = true })
assert(not recordTimer.showing and window.visible and presentedSince(window, before), "a failure presents the window")
window.calls[#window.calls].callback(true)

-- 6. An OS close, then recovery through focus.
window:closeFromOS()
post(message(window, { action = "cancelCapture" }))
assert(not window.controller.callback and #messages == 3 and pendingReasserts() == 0)
assert(not view.isShowing(), "an OS-closed window is not showing")
view.render({ preview = false, busy = "verify", feedback = "still active" })
assert(#windows == 1, "a state update must not resurrect a closed live window")
view.focus()
local reopened = assert(windows[2])
assert(reopened.shows == 1 and reopened.levelValue == NORMAL and pendingReasserts() == 1, "reopened and presented")
local reopenedTimer = lastTimer(0.8)
local reopenedPost = reopened.controller.callback
post(message(reopened, "ready"))
assert(#reopened.calls == 0, "stale content controller")
reopenedPost(message(reopened, "ready"))
assert(reopened.calls[1].script:find("still active", 1, true))
window.calls[#window.calls].callback(nil, {})
reopenedPost(message(reopened, { action = "cancelCapture" }))
assert(#messages == 4 and messages[4].action == "cancelCapture")
reopened.calls[1].callback(nil, { description = "renderer lost" })
view.focus()
assert(reopened.deleted and not reopened.windowCallbackValue and reopened.controller.callback ~= reopenedPost)
assert(#windows == 3, "explicit focus recovers from lost WebKit")
assert(reopenedTimer.stopped, "discarding a window stops its re-assert timer")
before = mark(reopened)
fire(reopenedTimer)
assert(untouchedSince(reopened, before), "a discarded window's timer does nothing")

-- 7. Hide: the window goes, renders still reach the page, only focus() brings it back.
local third = windows[3]
local thirdTimer = lastTimer(0.8)
local thirdPost = third.controller.callback
thirdPost(message(third, "ready"))
assert(#third.calls == 1)
third.calls[1].callback(true)
local levels = #third.levels
hides = third.hides
view.hide()
assert(not third.visible and third.hides == hides + 1 and #third.levels == levels, "hide hides and sets no level")
assert(thirdTimer.stopped, "hide stops the re-assert timer")
assert(view.isShowing() == false, "a hidden window is not showing")
view.hide()
assert(not third.visible, "hiding twice is harmless")
before = mark(third)
view.render({ preview = false, feedback = "while hidden" })
assert(#third.calls == 2 and third.calls[2].script:find("while hidden", 1, true), "renders still reach the page")
third.calls[2].callback(true)
view.render({ preview = false, busy = "photo" })
third.calls[3].callback(true)
view.render({ preview = false })
third.calls[4].callback(true)
fire(thirdTimer)
assert(untouchedSince(third, before) and not third.visible, "while hidden nothing shows or focuses the panel")
view.focus()
assert(third.visible and presentedSince(third, before), "focus brings a hidden panel back")
assert(view.isShowing() == true, "focus makes it showing again")
view.hide()
view.close()
assert(third.deleted and pendingReasserts() == 0)
assert(view.isShowing() == false, "a closed view is not showing")
local focusBeforeFresh = focusCalls
view.render({ preview = false })
local fourth = assert(windows[4])
assert(fourth.visible and fourth.shows == 1 and focusCalls == focusBeforeFresh + 1, "after close a render opens presented")
before = mark(fourth)
frontPid = OTHER
fire(lastTimer(0.8))
assert(presentedSince(fourth, before), "the fresh panel is not tucked away")
view.close()

-- 8. The re-assert timer leaves Hammerspoon alone when it is already in front, and waits out captures.
view.render({ preview = false })
local fifth = assert(windows[5])
before = mark(fifth)
frontPid = HAMMERSPOON
fire(lastTimer(0.8))
assert(untouchedSince(fifth, before), "no re-assert with Hammerspoon in front")
view.close()
frontPid = OTHER
view.render({ preview = false })
local sixth = assert(windows[6])
local sixthTimer = lastTimer(0.8)
view.render({ preview = false, busy = "upload" })
before = mark(sixth)
fire(sixthTimer)
assert(untouchedSince(sixth, before) and not sixth.visible, "no re-assert during a capture")
view.close()
local reassertCount = #timersWith(0.8)
focusBeforeFresh = focusCalls
view.render({ preview = false, busy = "photo" })
local seventh = assert(windows[7])
assert(seventh.shows == 0 and focusCalls == focusBeforeFresh and #timersWith(0.8) == reassertCount,
  "opening during a capture does not present")
view.render({ preview = false })
assert(seventh.visible and seventh.shows == 1 and focusCalls == focusBeforeFresh + 1, "the capture ending presents")
view.close()

-- 9. The preview: floating, presented, closable with Escape, never hidden by a hide message.
font = nil
desktop = { x = 10, y = 25, w = 400, h = 290 }
focusBeforeFresh = focusCalls
view.render({ preview = true })
local preview = assert(windows[8])
assert(preview.placement.x == 22 and preview.placement.y == 37)
assert(preview.placement.w == 376 and preview.placement.h == 266)
assert(preview.markup:find('base64,"', 1, true))
assert(preview.closeOnEscapeValue and preview.windowStyleValue[2] == "closable")
assert(preview.levelValue == NORMAL and allNormal(preview), "the preview has the normal level too")
assert(preview.shows == 1 and focusCalls == focusBeforeFresh + 1 and pendingReasserts() == 1, "preview open presents once")
local previewTimer = lastTimer(0.8)
local previewPost = preview.controller.callback
previewPost(message(preview, "ready"))
previewPost(message(preview, { action = "hide" }))
previewPost(message(preview, { action = "planned" }))
assert(#messages == 4, "a preview page cannot hide or complete step 1")
previewPost(message(preview, { action = "closePreview" }))
assert(#messages == 5 and messages[5].action == "closePreview")
local zeroTimers = #timersWith(0)
preview:closeFromOS() -- Escape may be handled by the native window.
assert(previewTimer.stopped and #timersWith(0) == zeroTimers + 1, "an OS close stops the re-assert timer")
before = mark(preview)
fire(previewTimer)
assert(untouchedSince(preview, before), "a closed window's timer does nothing")
fire(lastTimer(0))
assert(#messages == 6 and messages[6].action == "closePreview")
view.close()

view.render({ preview = true })
local closedReassert = lastTimer(0.8)
windows[9]:closeFromOS()
local previousCloseTimer = lastTimer(0)
view.close()
assert(closedReassert.stopped and previousCloseTimer.stopped)
view.render({ preview = true })
previousCloseTimer.callback()
previewPost(message(preview, { action = "closePreview" }))
assert(#messages == 6, "post-close callbacks must not affect a later preview")
view.close()
assert(#windows == 10 and windows[10].deleted and controllers == 1 and not windows[10].controller.callback)
-- 9. Kevin's Hammerspoon loads hs.pasteboard, which makes WebKit's URLs arrive as { url = … } tables.
-- The panel must still load its own page then, and still refuse everything else.
view.render({ preview = false })
local tableWindow = windows[#windows]
local tablePolicy = tableWindow.policyCallbackValue
local function nsurl(text) return { __luaSkinType = "NSURL", url = text } end
assert(not tablePolicy("navigationAction", tableWindow, {
  navigationType = "other", request = { URL = nsurl("https://example.invalid") }, targetFrame = { mainFrame = true },
}), "a table URL elsewhere must be refused")
assert(not tablePolicy("navigationAction", tableWindow, {
  navigationType = "other", request = { URL = {} }, targetFrame = { mainFrame = true },
}), "a table without a url must be refused")
local tableHome = { navigationType = "other", request = { URL = nsurl("about:blank") }, targetFrame = { mainFrame = true } }
assert(tablePolicy("navigationAction", tableWindow, tableHome), "the page must load when its URL is a table")
assert(not tablePolicy("navigationAction", tableWindow, tableHome), "only the first load is allowed")
assert(tablePolicy("navigationResponse", tableWindow, { forMainFrame = true, response = { URL = nsurl("about:blank") } }))
assert(not tablePolicy("navigationResponse", tableWindow, { forMainFrame = true, response = { URL = nsurl("https://example.invalid") } }))
view.close()

-- 10. Closing during a screen recording hides the timer; a recording with no window still offers Stop.
view.render({ preview = false })
local last = windows[#windows]
view.render({ preview = false, busy = "record" })
assert(recordTimer.showing and not last.visible)
view.close()
assert(not recordTimer.showing and last.deleted, "close hides the timer")
view.render({ preview = false, busy = "record" })
assert(recordTimer.showing and windows[#windows].shows == 0, "opening during a recording shows only the timer")
view.close()
assert(not recordTimer.showing)

do
  frontPid = OTHER
  local waiting = true
  local behind = assert(loadfile("action_require_progress_proof/view.lua", "t", env))()({
    recordTimer = recordTimer, suspended = function() return waiting end,
  })
  behind.bind(function() end)
  local reasserts, focusBefore = #timersWith(0.8), focusCalls
  behind.render({ preview = false, feedback = "resume" })
  local background = windows[#windows]
  assert(background.shows == 1 and background.visible, "a suspended open shows the window")
  assert(background.levelValue == NORMAL and allNormal(background), "at the normal level")
  assert(focusCalls == focusBefore and frontPid == OTHER, "without activating Hammerspoon")
  assert(#timersWith(0.8) == reasserts and pendingReasserts() == 0, "or scheduling a re-assert")
  assert(behind.isShowing() == false, "behind the app in use")
  local beforeFocus = mark(background)
  behind.focus()
  assert(presentedSince(background, beforeFocus) and behind.isShowing(), "focus presents it")
  behind.close()

  frontPid, waiting = OTHER, false
  focusBefore = focusCalls
  behind.render({ preview = false })
  local normal = windows[#windows]
  assert(normal.shows == 1 and focusCalls == focusBefore + 1 and pendingReasserts() == 1, "a normal open presents")
  frontPid, waiting = OTHER, true
  local beforeReassert = mark(normal)
  fire(lastTimer(0.8))
  assert(untouchedSince(normal, beforeReassert), "no re-assert while suspended")
  behind.close()
  behind.render({ preview = true })
  assert(pendingReasserts() == 1, "a preview always opens in front")
  behind.close()
end

-- 12. Hiding returns to the app that was in front before the window was presented.
do
  local activations = 0
  local other = { pid = function() return OTHER end, activate = function() activations = activations + 1 end }
  local own = { pid = function() return HAMMERSPOON end, activate = function() error("never itself") end }
  local frontmost = env.hs.application.frontmostApplication
  env.hs.application.frontmostApplication = function() return frontPid == OTHER and other or own end
  local waiting = false
  local hidden = assert(loadfile("action_require_progress_proof/view.lua", "t", env))()({
    recordTimer = recordTimer, suspended = function() return waiting end,
  })
  hidden.bind(function() end)
  frontPid = OTHER
  hidden.render({ preview = false })
  hidden.focus()
  hidden.hide()
  assert(activations == 1, "hide activates the app that was in front")
  hidden.focus()
  frontPid = OTHER
  hidden.hide()
  assert(activations == 1, "hide activates nothing when Hammerspoon is not in front")
  hidden.close()
  waiting = true
  hidden.render({ preview = false })
  waiting = false
  assert(windows[#windows].shows == 1, "a suspended open still shows the window")
  hidden.close()
  env.hs.application.frontmostApplication = frontmost
end

do
  local types = { keyDown = 1, keyUp = 2, flagsChanged = 3, leftMouseDown = 4, leftMouseUp = 5,
    leftMouseDragged = 6, scrollWheel = 7, mouseMoved = 8 }
  local taps, ticks, watchers = {}, {}, {}
  local waiting, refused, attempts, answering = false, false, 0, true
  local function resource(list, fn)
    local made = { fn = fn, stops = 0, healthy = true }
    function made:start() return self end
    function made:stop() self.stops = self.stops + 1 end
    list[#list + 1] = made
    return made
  end
  env.dofile = function(path) return assert(loadfile(path, "t", env))() end
  env.hs.eventtap = { event = { types = types, properties = { eventTargetUnixProcessID = 1 } } }
  env.hs.keycodes = { map = { [1] = "q", [2] = "a", [3] = "left" } }
  env.hs.application.watcher = { activated = 5, new = function(fn) return resource(watchers, fn) end }
  env.hs.timer.doEvery = function(delay, fn) assert(delay == 0.2); return resource(ticks, fn) end
  env.hs.screen.allScreens = function() return { { frame = function() return desktop end } } end
  local guard = {
    start = function(fn)
      attempts = attempts + 1
      if refused then return nil, "refused" end
      return resource(taps, fn)
    end,
    isHealthy = function(tap) return tap.healthy end,
  }
  local locked = assert(loadfile("action_require_progress_proof/view.lua", "t", env))()({
    recordTimer = recordTimer, inputGuard = guard, suspended = function() return waiting end,
  })
  locked.bind(function() end)

  local function newest() return windows[#windows] end
  local function tick(count)
    for _ = 1, count or 1 do
      ticks[#ticks].fn()
      local calls = newest().calls
      local last = calls[#calls]
      if answering and last and last.script == "true" and not last.answered then
        last.answered = true
        last.callback(true)
      end
    end
  end
  local function load()
    local window = newest()
    window.controller.callback(message(window, "ready"))
    window.calls[1].callback(true)
    window.windowCallbackValue("focusChange", window, true)
    frontPid = HAMMERSPOON
    return window
  end
  local function blocked(kind, options)
    options = options or {}
    return taps[#taps].fn({
      getProperty = function() return 0 end,
      location = function() return options.point end,
      getFlags = function() return { cmd = options.cmd } end,
      getKeyCode = function() return options.key or 0 end,
    }, kind)
  end
  local function quits() return blocked(types.keyDown, { cmd = true, key = 1 }) end

  locked.render({ preview = false })
  locked.setLocked(true)
  locked.setLocked(true)
  assert(#ticks == 1 and #watchers == 1, "one timer and one watcher")
  tick(3)
  assert(#taps == 0, "no tap before the page is usable")
  local first = load()
  tick()
  assert(#taps == 1 and quits(), "the lock is on")
  assert(not blocked(types.keyDown, { key = 2 }) and not blocked(types.keyDown, { cmd = true, key = 3 }), "typing works")
  local frame = first:frame()
  assert(not blocked(types.leftMouseDown, { point = { x = frame.x, y = frame.y } }), "inside clicks work")
  assert(blocked(types.leftMouseDown, { point = { x = frame.x - 1, y = frame.y } }), "outside clicks do not")
  tick(40)
  assert(newest() == first and #taps == 1 and quits(), "an answering page stays locked")

  local before = mark(first)
  frontPid = OTHER
  watchers[1].fn(nil, 5)
  assert(presentedSince(first, before), "another app in front brings it back at once")
  before = mark(first)
  frontPid = OTHER
  tick()
  assert(presentedSince(first, before), "and so does the tick")

  waiting = true
  assert(not quits(), "a suspended lock blocks nothing")
  before = mark(first)
  frontPid = OTHER
  watchers[1].fn(nil, 5)
  tick(40)
  assert(untouchedSince(first, before) and taps[1].stops == 1 and #taps == 1, "and leaves focus alone")
  waiting = false
  tick()
  assert(presentedSince(first, before) and #taps == 2 and quits(), "it locks again afterwards")

  taps[2].healthy, refused, attempts = false, true, 0
  before = mark(first)
  frontPid = OTHER
  tick()
  assert(taps[2].stops == 1 and attempts == 1 and presentedSince(first, before), "a refused tap still presents")
  tick(10)
  assert(attempts == 1, "retries wait")
  refused = false
  tick()
  assert(attempts == 2 and #taps == 3 and quits(), "then the tap returns")

  desktop = { x = 0, y = 500, w = 1000, h = 700 }
  tick()
  local moved = first:frame()
  assert(moved.x == 240 and moved.y == 500 + (700 - moved.h) // 2, "a changed screen recentres it")

  tick(5)
  answering = false
  tick(14)
  assert(not quits(), "a silent page stops blocking")
  tick(25)
  local second = newest()
  assert(second ~= first and first.deleted and not quits(), "and is reopened without blocking")
  tick(25)
  local third = newest()
  assert(third ~= second and second.deleted, "a page that never loads is reopened too")
  answering = true
  load()
  tick()
  assert(quits(), "the reopened page locks")
  third.windowCallbackValue("focusChange", third, false)
  assert(blocked(types.keyDown, { key = 2 }), "nothing passes while another window has the keyboard")

  third:closeFromOS()
  assert(not quits(), "a closed window blocks nothing")
  tick(25)
  assert(newest() ~= third, "and is reopened")
  load()
  tick()
  local count, last = #windows, taps[#taps]
  locked.setLocked(false)
  locked.setLocked(false)
  assert(last.stops == 1 and ticks[1].stops == 1 and watchers[1].stops == 1, "released once")
  before = mark(newest())
  frontPid = OTHER
  ticks[1].fn()
  watchers[1].fn(nil, 5)
  assert(untouchedSince(newest(), before) and #windows == count and not quits(), "then nothing holds it")
  locked.hide()
  assert(not newest().visible, "and it can be hidden")

  locked.setLocked(true)
  locked.close()
  locked.close()
  assert(ticks[2].stops == 1 and watchers[2].stops == 1, "close releases a lock once")
end
print("Native view bridge and window lifecycle passed")
