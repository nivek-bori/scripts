local windows, controller, subjects = {}, {}, {}
local frontPID, focuses = 300, 0
function controller:setCallback(callback) self.callback = callback end

local function newWindow(frame)
  local window = { rect = frame }
  function window:frame() return self.rect end
  function window:delete() self.deleted = true end
  function window:show() self.shown = true; return self end
  for _, method in ipairs({
    "windowStyle", "transparent", "shadow", "allowTextEntry", "closeOnEscape", "deleteOnClose",
    "allowNewWindows", "allowNavigationGestures", "behaviorAsLabels", "level", "windowTitle", "policyCallback",
    "navigationCallback", "windowCallback", "html", "hide", "evaluateJavaScript",
  }) do
    window[method] = function(self, argument)
      self[method .. "Arg"] = argument
      return self
    end
  end
  windows[#windows + 1] = window
  return window
end

hs = {
  processInfo = { processID = 300 },
  application = { frontmostApplication = function() return { pid = function() return frontPID end } end },
  focus = function() focuses = focuses + 1 end,
  screen = { mainScreen = function() return { frame = function() return { x = 100, y = 50, w = 800, h = 600 } end } end },
  drawing = { windowLevels = { floating = 3 } },
  base64 = { encode = function() return "font" end },
  json = { encode = function(message) return '{"phase":"' .. (message.phase or '') .. '"}' end },
  webview = { new = newWindow, usercontent = {
    new = function(channel) assert(channel == "focusImpulse"); return controller end,
  } },
}

local view = dofile("action_name_the_impulse/view.lua")()
local function submit(answer) subjects[#subjects + 1] = answer end
local draft
assert(view.open(submit, function(answer) draft = answer end, { phase = "idle" }))
local window = windows[1]
assert(view.status() == "opening" and not window.shown)
assert(window.windowStyleArg[1] == "borderless" and not window.closeOnEscapeArg)
assert(window.htmlArg:find('name the impulse', 1, true) and not window.htmlArg:find('__DM_SANS_BASE64__', 1, true))
local frame = window:frame()
assert(view.contains({ x = frame.x, y = frame.y }))
assert(not view.contains({ x = frame.x + frame.w, y = frame.y }))

local function navigation(url, mainFrame)
  return { navigationType = "other", request = { URL = url }, targetFrame = { mainFrame = mainFrame } }
end
assert(not window.policyCallbackArg("navigationAction", window, navigation("https://example.org", true)))
assert(not window.policyCallbackArg("navigationAction", window, navigation("about:blank", false)))
assert(window.policyCallbackArg("navigationAction", window, navigation({ url = "about:blank" }, true)))
assert(not window.policyCallbackArg("navigationAction", window, navigation("about:blank", true)))
assert(window.policyCallbackArg("navigationResponse", window, { response = { URL = "about:blank" }, forMainFrame = true }))

local function message(body, source, channel, mainFrame)
  return { body = body, name = channel or "focusImpulse", webView = source or window,
    frameInfo = { mainFrame = mainFrame ~= false } }
end
controller.callback(message("ready", {}, nil))
controller.callback(message("ready", nil, "wrong"))
controller.callback(message("ready", nil, nil, false))
controller.callback(message({ action = "submit", answer = "too early" }))
assert(view.status() == "opening" and #subjects == 0)
controller.callback(message("ready"))
assert(view.status() == "ready" and window.shown and focuses == 1)
assert(window.evaluateJavaScriptArg == 'window.renderImpulse({"phase":"idle"})')
controller.callback(message({ action = "edit", answer = "draft" }))
assert(draft == "draft" and #subjects == 0)
assert(not view.isFocused())
window.windowCallbackArg("focusChange", window, true)
assert(view.isFocused())
window:level(0)
view.show()
assert(window.levelArg == hs.drawing.windowLevels.floating)
frontPID = 301
assert(not view.isFocused())
controller.callback(message({ action = "submit", answer = "accepted" }))
assert(#subjects == 1 and subjects[1] == "accepted")
view.render({ phase = "reviewing" })
assert(window.evaluateJavaScriptArg == 'window.renderImpulse({"phase":"reviewing"})')

local stale = controller.callback
assert(view.open(submit) and window.deleted)
stale(message({ action = "submit", answer = "old" }))
assert(#subjects == 1 and view.status() == "opening")
windows[2].navigationCallbackArg("didFailProvisionalNavigation", windows[2])
assert(view.status() == "failed")
view.show()
assert(not windows[2].shown)
view.close()
assert(windows[2].deleted and view.status() == "closed" and not controller.callback)

print("Name the impulse view passed")
